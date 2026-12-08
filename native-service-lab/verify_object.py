"""Validate relocatable iOS device objects, not signed executables."""
import pathlib
import struct
import sys

def verify(path, subtype):
    data = pathlib.Path(path).read_bytes()
    magic, cpu, sub, kind, count, size, flags, reserved = struct.unpack_from("<8I", data)
    assert magic == 0xfeedfacf and cpu == 0x0100000c, path
    assert sub & 0xffffff == subtype and kind == 1, (path, sub, kind)
    assert 32 + size <= len(data), path
    offset = 32
    builds = []
    for _ in range(count):
        assert offset + 8 <= 32 + size
        cmd, length = struct.unpack_from("<2I", data, offset)
        assert length >= 8 and offset + length <= 32 + size
        if cmd == 0x32:
            assert length >= 24
            builds.append(struct.unpack_from("<3I", data, offset + 8))
        offset += length
    assert offset == 32 + size
    assert len(builds) == 1 and builds[0][0] == 2 and builds[0][1] == 0x100000, builds
    print(f"PASS {pathlib.Path(path).name}: iOS device object, subtype {subtype}, deployment target 16.0")

if __name__ == "__main__":
    verify(sys.argv[1], int(sys.argv[2]))
