"""Strict static contract for a deliberately inert, non-production DEB fixture."""
import io
import pathlib
import subprocess
import tarfile

PACKAGE = "com.swapfix.servicecontract.fixture"
VERSION = "1.2.0~contract1"
PAYLOAD = "usr/share/doc/swapfix-service-contract/README.txt"
CONTENTS = b"Host-only inert package contract fixture. Not SwapFix or a service.\n"
FIELDS = {
    "Package": PACKAGE, "Version": VERSION, "Architecture": "iphoneos-arm64e",
    "Maintainer": "SwapFix laboratory", "Description": "Inert package contract fixture; not for installation.",
    "Depends": "firmware (>= 16.0)",
}

def require(ok, message):
    if not ok:
        raise ValueError(message)

def normalize(name):
    if name in (".", "./"):
        return ""
    p = name[2:] if name.startswith("./") else name
    p = p.rstrip("/")
    require(bool(p) and not p.startswith("/") and
            all(x not in ("", ".", "..") for x in p.split("/")), "unsafe archive path")
    return p

def archive(path, arg):
    data = subprocess.check_output(["dpkg-deb", arg, str(path)])
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:") as t:
        entries = {}
        for m in t:
            p = normalize(m.name)
            require(p not in entries, "duplicate archive path")
            require(m.uid == 0 and m.gid == 0, "unexpected archive ownership")
            require(not (m.mode & 0o7022), "unsafe archive permissions")
            require(m.isdir() or m.isfile(), "non-regular archive entry")
            require(m.size <= 65536, "unexpected fixture size")
            entries[p] = (m, t.extractfile(m).read() if m.isfile() else None)
        return entries

def validate(path):
    ctrl = archive(path, "--ctrl-tarfile")
    require(set(ctrl) == {"", "control"} and ctrl[""][0].isdir() and
            ctrl["control"][0].isfile(), "unexpected control entry or script")
    raw = ctrl["control"][1].decode("utf-8")
    fields = {}
    for line in raw.splitlines():
        if not line:
            continue
        require(": " in line, "unexpected control syntax")
        k, v = line.split(": ", 1)
        require(k not in fields, "duplicate field")
        fields[k] = v
    require(fields == FIELDS, "unexpected control field, dependency or package relationship")
    fs = archive(path, "--fsys-tarfile")
    dirs = {""} | {str(p) for p in pathlib.PurePosixPath(PAYLOAD).parents if str(p) != "."}
    require(set(fs) == dirs | {PAYLOAD}, "unexpected payload entry")
    require(all(fs[p][0].isdir() for p in dirs), "non-directory ancestor")
    m, data = fs[PAYLOAD]
    require(m.isfile() and m.mode == 0o644 and data == CONTENTS, "fixture payload is not inert")
    return {"package": PACKAGE, "version": VERSION, "fixtureOnly": True,
            "maintainerScripts": False, "automaticService": False,
            "pythonRuntimeDependency": False, "deviceDeploymentVerified": False}
