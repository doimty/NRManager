#!/usr/bin/env python3
"""Fail unless every arm64e slice of each Mach-O carries the versioned ptrauth ABI.

A slice with cpusubtype 0x00000002 (unversioned) crashed iOS 15 processes in
libobjc before any code ran; good builds have 0x80000002.
"""
import struct
import sys

CPU_TYPE_ARM64 = 0x0100000C
PTRAUTH_ABI = 0x80000000


def slices(data):
    magic = struct.unpack(">I", data[:4])[0]
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        count = struct.unpack(">I", data[4:8])[0]
        wide = magic == 0xCAFEBABF
        size = 32 if wide else 20
        for i in range(count):
            entry = data[8 + i * size: 8 + (i + 1) * size]
            yield struct.unpack(">ii", entry[:8])
    else:
        yield struct.unpack("<ii", data[4:12])


def main(paths):
    ok = True
    for path in paths:
        with open(path, "rb") as handle:
            data = handle.read(4096)
        for cputype, subtype in slices(data):
            cputype &= 0xFFFFFFFF
            subtype &= 0xFFFFFFFF
            if cputype == CPU_TYPE_ARM64 and (subtype & 0xFF) == 2:
                good = bool(subtype & PTRAUTH_ABI)
                print(f"{path}: arm64e cpusubtype=0x{subtype:08x} {'ok' if good else 'UNVERSIONED'}")
                ok &= good
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
