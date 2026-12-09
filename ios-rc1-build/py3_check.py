"""Independent py3 configuration validator. No system policy or service operations."""
import argparse
from collections import deque
from decimal import Decimal, InvalidOperation
import json
import math
import os
from pathlib import Path
import plistlib
import re
import shutil
import sys
import tempfile

LIMIT = 1024 * 1024
CAPACITIES = {Decimal(x): x for x in ('0.625', '1', '2', '3', '4')}
FLAGS = {'swap_all_apps': True, 'enable_apply': False, 'patch_vm_config': False}

class ConfigError(ValueError):
    pass

def parse_config(data):
    if not isinstance(data, bytes) or not 0 < len(data) <= LIMIT:
        raise ConfigError('invalid_size')
    try:
        raw = plistlib.loads(data)
    except Exception:
        raise ConfigError('invalid_plist') from None
    if type(raw) is not dict:
        raise ConfigError('not_dictionary')
    value = raw.get('swap_gb', '2')
    if type(value) is str:
        if len(value) > 32 or not re.fullmatch(r'[0-9]+(?:\.[0-9]+)?', value):
            raise ConfigError('invalid_capacity')
    elif type(value) not in (int, float):
        raise ConfigError('invalid_capacity')
    elif type(value) is float and not math.isfinite(value):
        raise ConfigError('invalid_capacity')
    try:
        capacity = CAPACITIES.get(Decimal(str(value)))
    except (InvalidOperation, ValueError):
        capacity = None
    if capacity is None:
        raise ConfigError('unsupported_capacity')
    flags = {}
    for key, default in FLAGS.items():
        flag = raw.get(key, default)
        if type(flag) is not bool:
            raise ConfigError('invalid_boolean:' + key)
        flags[key] = flag
    bids = raw.get('protect_bids', [])
    if type(bids) is not list or any(type(x) is not str or not x.strip() for x in bids):
        raise ConfigError('invalid_protection_list')
    return {'capacityGiB': capacity, 'capacityPresent': 'swap_gb' in raw,
            'capacityStoredType': 'string' if type(value) is str else 'number',
            'swapAllAppsRequested': flags['swap_all_apps'],
            'legacyEnableRequested': flags['enable_apply'],
            'patchRequested': flags['patch_vm_config'],
            'protectedAppCount': len(set(bids)), 'duplicateAppCount': len(bids)-len(set(bids))}

def report(data):
    result = {'scope': 'configuration_validation_only', 'policySupported': False,
              'policyApplied': False, 'automaticService': False,
              'memoryObservation': 'not_queried', 'systemRestore': 'not_applicable'}
    try:
        result.update(configValid=True, requested=parse_config(data))
        # Do not interpret historical enable_apply as authorization to apply a policy.
        result['policyState'] = 'unsupported'
        return result, 0
    except ConfigError as exc:
        result.update(configValid=False, error=str(exc), policyState='unsupported')
        return result, 2

def encode(value):
    return (json.dumps(value, ensure_ascii=False, allow_nan=False, sort_keys=True)+'\n').encode('utf-8')

class Snapshot:
    """Own newly-created private directory only; no caller-provided system paths."""
    def __init__(self):
        self.root = Path(tempfile.mkdtemp(prefix='swapfix-py3-review-'))
        self.events = deque(maxlen=32)
    def _atomic(self, name, data):
        fd, tmp = tempfile.mkstemp(prefix='.pending-', dir=self.root)
        try:
            with os.fdopen(fd, 'wb') as stream:
                stream.write(data)
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(tmp, self.root / name)
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)
    def write(self, value):
        event = {'event':'configuration_checked', 'valid':value['configValid'],
                 'policyApplied':False, 'error':value.get('error')}
        # Commit status and bounded event history together. A failed replace must
        # leave both the previous disk snapshot and in-memory history unchanged.
        pending = deque(self.events, maxlen=self.events.maxlen)
        pending.append(event)
        envelope = {'schemaVersion': 1, 'status': value, 'events': list(pending)}
        self._atomic('snapshot.json', encode(envelope))
        self.events = pending
    def close(self):
        shutil.rmtree(self.root)

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--snapshot', action='store_true', help='retain a private diagnostic snapshot in a new temporary directory')
    args = ap.parse_args(argv)
    snap = None
    try:
        value, code = report(sys.stdin.buffer.read(LIMIT+1))
        if args.snapshot:
            snap = Snapshot()
            snap.write(value)
            value['snapshotDirectory'] = str(snap.root)
        sys.stdout.buffer.write(encode(value))
        sys.stdout.buffer.flush()
        return code
    except OSError:
        if snap is not None:
            try:
                snap.close()
            except OSError:
                pass
        print('snapshot_or_io_failed', file=sys.stderr)
        return 1

if __name__ == '__main__':
    raise SystemExit(main())
