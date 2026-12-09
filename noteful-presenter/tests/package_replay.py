#!/usr/bin/env python3
"""Build the SideStore input from the verified Retention IPA and iOS dylib."""

import argparse
import hashlib
import os
import struct
import tempfile
import zipfile
from copy import copy
from pathlib import Path

RETENTION_SHA256 = "f8863b514559606e0c05be930c8d98c2a9473e536ecfa272a4ef076b3eabc662"
TARGET = "Payload/Noteful.app/Frameworks/NFViewport.dylib"
EXECUTABLE = "Payload/Noteful.app/Noteful"
PROMOTION = "Payload/Noteful.app/SupportWelcome-Analytics.dylib"
PROMOTION_LINK = b"@executable_path/SupportWelcome-Analytics.dylib"


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify_dylib(data):
    if len(data) < 32:
        raise ValueError("Truncated Mach-O header")
    magic, cpu, _, kind, count, size, _, _ = struct.unpack_from("<8I", data)
    if (magic, cpu, kind) != (0xFEEDFACF, 0x0100000C, 6):
        raise ValueError("Expected an ARM64 Mach-O dynamic library")
    cursor, end = 32, 32 + size
    if end > len(data) or count > size // 8:
        raise ValueError("Invalid Mach-O load commands")
    install_name, platform = None, None
    for _ in range(count):
        command, length = struct.unpack_from("<II", data, cursor)
        if length < 8 or length % 8 or cursor + length > end:
            raise ValueError("Invalid Mach-O load command")
        if command == 0xD:
            if length < 24:
                raise ValueError("Truncated install name command")
            (offset,) = struct.unpack_from("<I", data, cursor + 8)
            if offset < 24 or offset >= length:
                raise ValueError("Invalid install name offset")
            install_name = data[cursor + offset:cursor + length].split(b"\0", 1)[0]
        if command == 0x32:
            if length < 24:
                raise ValueError("Truncated platform command")
            (platform,) = struct.unpack_from("<I", data, cursor + 8)
        cursor += length
    if cursor != end or install_name != b"@rpath/NFViewport.dylib" or platform != 2:
        raise ValueError("Expected the iOS NFViewport.dylib build")
    if b"drawable_presented" not in data or b"native_grid_checked" not in data:
        raise ValueError("Expected the drawable replay diagnostic build")


def remove_promotional_link(data):
    """Remove only the verified welcome-screen library's load command."""
    if len(data) < 32:
        raise ValueError("Truncated app header")
    magic, cpu, _, kind, count, size, _, _ = struct.unpack_from("<8I", data)
    if (magic, cpu, kind) != (0xFEEDFACF, 0x0100000C, 2):
        raise ValueError("Expected the verified ARM64 app executable")
    cursor, end = 32, 32 + size
    if end > len(data) or count > size // 8:
        raise ValueError("Invalid load command table")
    retained, removed = [], 0
    for _ in range(count):
        if cursor + 8 > end:
            raise ValueError("Truncated load command")
        command, length = struct.unpack_from("<II", data, cursor)
        if length < 8 or length % 8 or cursor + length > end:
            raise ValueError("Invalid load command")
        raw = data[cursor:cursor + length]
        match = False
        if command == 0xC:
            if length < 24:
                raise ValueError("Truncated library command")
            (offset,) = struct.unpack_from("<I", raw, 8)
            if offset < 24 or offset >= length:
                raise ValueError("Invalid library name offset")
            match = raw[offset:].split(b"\\0", 1)[0] == PROMOTION_LINK
        if match:
            removed += 1
        else:
            retained.append(raw)
        cursor += length
    if cursor != end or removed != 1:
        raise ValueError("Expected exactly one known promotional library command")
    commands = b"".join(retained)
    result = bytearray(data)
    struct.pack_into("<II", result, 16, count - 1, len(commands))
    result[32:end] = commands + bytes(size - len(commands))
    return bytes(result)


def package(source_path, dylib_path, output_path):
    if sha256(source_path) != RETENTION_SHA256:
        raise ValueError("Base IPA differs from the verified Native Tile Retention file")
    dylib = dylib_path.read_bytes()
    verify_dylib(dylib)
    fd, name = tempfile.mkstemp(dir=output_path.parent, suffix=".ipa")
    os.close(fd)
    pending = Path(name)
    try:
        with zipfile.ZipFile(source_path) as source:
            names = source.namelist()
            if len(names) != len(set(names)) or not {TARGET, EXECUTABLE, PROMOTION}.issubset(names):
                raise ValueError("Invalid or ambiguous base IPA entries")
            executable = remove_promotional_link(source.read(EXECUTABLE))
            with zipfile.ZipFile(pending, "w") as output:
                output.comment = source.comment
                for info in source.infolist():
                    if info.filename == PROMOTION:
                        continue
                    data = dylib if info.filename == TARGET else executable if info.filename == EXECUTABLE else source.read(info.filename)
                    output.writestr(copy(info), data)
            with zipfile.ZipFile(pending) as output:
                expected = [entry for entry in names if entry != PROMOTION]
                if output.namelist() != expected or output.testzip():
                    raise ValueError("Archive integrity check failed")
                changed = {entry for entry in expected if source.read(entry) != output.read(entry)}
                if changed != {TARGET, EXECUTABLE} or output.read(TARGET) != dylib or output.read(EXECUTABLE) != executable:
                    raise ValueError(f"Unexpected entry changes: {changed}")
        output_path.hardlink_to(pending)
    finally:
        pending.unlink(missing_ok=True)
    print(f"Verified {len(names)} source entries; replaced renderer and omitted only the known promotional welcome component.")
    print("The resulting archive requires normal signing before installation.")
    print(f"SHA-256 {sha256(output_path)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ("base", "dylib", "output"):
        parser.add_argument(argument, type=Path)
    args = parser.parse_args()
    package(args.base, args.dylib, args.output)
