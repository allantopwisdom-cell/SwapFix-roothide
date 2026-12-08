#!/usr/bin/env python3
"""Build a local py2 candidate from the exact user-supplied py1 DEB.
No device operations; never execute a maintainer script or daemon.
"""
import ast
import copy
import gzip
import hashlib
import io
import pathlib
import subprocess
import sys
import tarfile
import tempfile

BASE = '9cf45bc17857053cc4e7893861fae52b1a2e61cfa5d4d53ac556faf119dcec62'
PANEL = '5f7dc3509e813e32be86a337343ad5b29bfdf4d4f9d321586c20c72c77b099c2'
DAEMON = './var/jb/usr/local/bin/swapfixd.py'
VERSION = '1.1.0~py2'


def digest(data):
    return hashlib.sha256(data).hexdigest()


def replace_one(text, old, new):
    if text.count(old) != 1:
        raise ValueError('baseline anchor mismatch: ' + old[:70])
    return text.replace(old, new, 1)


def replace_func(text, name, replacement):
    nodes = [n for n in ast.parse(text).body if isinstance(n, ast.FunctionDef) and n.name == name]
    if len(nodes) != 1:
        raise ValueError('function not unique: ' + name)
    n = nodes[0]
    lines = text.splitlines(keepends=True)
    return ''.join(lines[:n.lineno - 1]) + replacement.rstrip() + '\n' + ''.join(lines[n.end_lineno:])


HELPERS = '''
def _read_prefs_strict():
    import plistlib
    import stat
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    try:
        fd = os.open(PREFS_PATH, flags)
    except FileNotFoundError:
        return {}
    with os.fdopen(fd, "rb") as f:
        meta = os.fstat(f.fileno())
        if not stat.S_ISREG(meta.st_mode) or meta.st_size > 1024 * 1024:
            raise ValueError("invalid preference file")
        data = f.read(1024 * 1024 + 1)
        if len(data) > 1024 * 1024:
            raise ValueError("preference file too large")
    prefs = plistlib.loads(data)
    if not isinstance(prefs, dict):
        raise ValueError("preference root must be a dictionary")
    for key in ("enable_apply", "swap_all_apps", "patch_vm_config"):
        if key in prefs and type(prefs[key]) is not bool:
            raise ValueError("invalid boolean: " + key)
    if "swap_gb" in prefs:
        val = prefs["swap_gb"]
        if type(val) not in (str, int, float) or not math.isfinite(float(val)):
            raise ValueError("invalid capacity")
    bids = prefs.get("protect_bids", [])
    if not isinstance(bids, list) or any(not isinstance(x, str) or not x for x in bids):
        raise ValueError("invalid protection list")
    return prefs


def _atomic_file(path, payload, private=False):
    import stat
    import tempfile
    import pwd
    folder = os.path.dirname(path) or "."
    try:
        meta = os.lstat(path)
        if not stat.S_ISREG(meta.st_mode):
            raise ValueError("refuse non-regular destination")
    except FileNotFoundError:
        meta = None
    fd, temp = tempfile.mkstemp(prefix=".swapfix-", dir=folder)
    try:
        with os.fdopen(fd, "wb") as f:
            if not private and os.geteuid() == 0:
                if meta is not None:
                    os.fchown(f.fileno(), meta.st_uid, meta.st_gid)
                else:
                    user = pwd.getpwnam("mobile")
                    os.fchown(f.fileno(), user.pw_uid, user.pw_gid)
            os.fchmod(f.fileno(), 0o600 if private or meta is None else stat.S_IMODE(meta.st_mode) & 0o777)
            f.write(payload)
            f.flush()
            os.fsync(f.fileno())
        os.replace(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


def target_device_ok():
    return sysctl_str("hw.machine") == "iPhone15,3" and sysctl_str("kern.osversion") == "20F66"
'''


def patch_source(text):
    text = replace_func(text, 'load_prefs', HELPERS + '''
def load_prefs():
    try:
        return _read_prefs_strict()
    except Exception as exc:
        log("配置无效；只读处理：%s" % type(exc).__name__)
        return {}
''')
    text = replace_func(text, 'apply_enabled', '''def apply_enabled(prefs):
    return isinstance(prefs, dict) and prefs.get("enable_apply") is True
''')
    text = replace_func(text, 'set_enabled', '''def set_enabled(on):
    import plistlib
    try:
        prefs = _read_prefs_strict()
        prefs["enable_apply"] = bool(on)
        _atomic_file(PREFS_PATH, plistlib.dumps(prefs))
        return True
    except Exception as exc:
        log("配置保存失败：%s" % type(exc).__name__)
        return False
''')
    text = replace_one(text, '        with open(STATUS_PATH, "w") as f:\n            json.dump(d, f, ensure_ascii=False, indent=1)\n    except Exception:\n        pass', '''        _atomic_file(STATUS_PATH, json.dumps(d, ensure_ascii=False, indent=1, allow_nan=False).encode("utf-8"), private=True)
    except Exception as exc:
        log("状态保存失败：%s" % type(exc).__name__)''')
    text = replace_one(text, 'def run_apply(probe):\n', '''def run_apply(probe):
    requested_probe = probe
    if not target_device_ok():
        log("设备或系统版本不匹配，停止处理")
        return False
''')
    text = replace_one(text, '    result = Apply.run(k, loc, prefs, probe)', '''    if not probe and (k.read_only or not apply_enabled(prefs)):
        log("写入许可已取消或访问层只读；仅探测")
        probe = True
    result = Apply.run(k, loc, prefs, probe)''')
    text = replace_one(text, '        return\n    log("kernel base=', '        return False\n    log("kernel base=')
    text = replace_one(text, '\n\ndef set_enabled(on):', '\n    return not result["errors"] and (requested_probe or not probe)\n\ndef set_enabled(on):')
    text = replace_one(text, '        run_apply(False)\n        return 0', '        return 0 if run_apply(False) else 1')
    text = replace_one(text, '        run_apply(True)\n        return 0', '        return 0 if run_apply(True) else 1')
    text = replace_one(text, '    run_apply(False)\n    if once:\n        return 0', '    last_ok = run_apply(False)\n    if once:\n        return 0 if last_ok else 1')
    text = replace_one(text, '            run_apply(False)\n', '            last_ok = run_apply(False)\n')
    text = replace_one(text, '            protect_tick(memctl, load_prefs())', '            if last_ok:\n                protect_tick(memctl, load_prefs())')
    text = replace_one(text, 'def main():\n', '''def main():
    if len(sys.argv) > 2 or (len(sys.argv) == 2 and sys.argv[1] not in ("--probe", "--apply-once", "--enable", "--disable")):
        log("无效参数，停止处理")
        return 2
    if not target_device_ok():
        log("设备或系统版本不匹配，停止处理")
        return 2
''')
    text = replace_one(text, '        set_enabled(False)\n', '        if not set_enabled(False):\n            return 1\n')
    text = replace_one(text, 'def protect_tick(memctl, prefs):\n', '''def protect_tick(memctl, prefs):
    if not apply_enabled(prefs) or not target_device_ok():
        return
''')
    # Preserve kernel locator, write methods and on-device packaging contract.
    ast.parse(text)
    return text


def read_member(blob, name):
    with tarfile.open(fileobj=io.BytesIO(blob), mode='r:gz') as src:
        return src.extractfile(name).read()


def rewrite_tar(blob, changes):
    result = io.BytesIO()
    with tarfile.open(fileobj=io.BytesIO(blob), mode='r:gz') as src:
        with gzip.GzipFile(fileobj=result, mode='wb', mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode='w', format=tarfile.GNU_FORMAT) as out:
                remaining = set(changes)
                for item in src:
                    info = copy.copy(item)
                    if item.isfile():
                        data = changes[item.name] if item.name in changes else src.extractfile(item).read()
                        remaining.discard(item.name)
                        info.size = len(data)
                        out.addfile(info, io.BytesIO(data))
                    else:
                        out.addfile(info)
                if remaining:
                    raise ValueError('missing members: ' + repr(remaining))
    return result.getvalue()


def build(source, dest):
    source, dest = pathlib.Path(source).resolve(), pathlib.Path(dest).resolve()
    if source == dest or digest(source.read_bytes()) != BASE:
        raise ValueError('expected exact known-good py1 input; never overwrite input')
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)
        names = ['debian-binary', 'control.tar.gz', 'data.tar.gz']
        parts = {n: subprocess.check_output(['ar', 'p', str(source), n]) for n in names}
        control = read_member(parts[names[1]], './control').decode('utf-8')
        control = replace_one(control, 'Version: 1.1.0~py1', 'Version: ' + VERSION)
        daemon = read_member(parts[names[2]], DAEMON).decode('utf-8')
        patched = patch_source(daemon)
        parts[names[1]] = rewrite_tar(parts[names[1]], {'./control': control.encode('utf-8')})
        parts[names[2]] = rewrite_tar(parts[names[2]], {DAEMON: patched.encode('utf-8')})
        for n, data in parts.items():
            (root / n).write_bytes(data)
        candidate = root / 'candidate.deb'
        subprocess.run(['ar', 'rcD', str(candidate), *names], cwd=root, check=True)
        dest.write_bytes(candidate.read_bytes())
    print(VERSION, digest(dest.read_bytes()), dest)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('usage: prepare_py2.py INPUT.deb OUTPUT.deb')
    build(sys.argv[1], sys.argv[2])
