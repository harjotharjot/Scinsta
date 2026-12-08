#!/usr/bin/env python3
"""Prepare a throwaway, arm64 simulator copy of the pinned V4 input.

The output is a simulator app bundle only. The script leaves the source IPA
untouched and rewrites Mach-O platform metadata without changing instructions.
"""

import argparse
import hashlib
import io
import plistlib
import stat
import struct
import zipfile
from pathlib import Path

V4_DIGEST = "60111c84b4d504dde97b55d1d8fa0ecfa0476ca772998d9075810312a9dd3d92"
ARM64 = 0x0100000C
THIN64 = b"\xcf\xfa\xed\xfe"
FAT32 = b"\xca\xfe\xba\xbe"
FAT64 = b"\xca\xfe\xba\xbf"
APP = "Payload/Noteful.app/"
PLATFORM_IOS = 2
PLATFORM_IOS_SIMULATOR = 7


def arm64_slice(data):
    if data[:4] not in (FAT32, FAT64):
        return data
    (count,) = struct.unpack_from(">I", data, 4)
    kind = ">IIQQII" if data[:4] == FAT64 else ">IIIII"
    matches = []
    for index in range(count):
        cpu, subtype, offset, length, *_ = struct.unpack_from(
            kind, data, 8 + struct.calcsize(kind) * index
        )
        if cpu == ARM64 and offset + length <= len(data):
            matches.append((subtype & 0xFFFFFF, offset, length))
    generic = next((item for item in matches if item[0] == 0), None)
    if generic is None:
        raise ValueError("Expected a generic arm64 slice in the universal dependency")
    _, offset, length = generic
    return data[offset:offset + length]


def simulator_macho(data):
    data = arm64_slice(data)
    if data[:4] != THIN64:
        return data
    cpu, = struct.unpack_from("<I", data, 4)
    if cpu != ARM64:
        raise ValueError(f"Unsupported CPU type 0x{cpu:x}")
    count, old_size = struct.unpack_from("<II", data, 16)
    end = 32 + old_size
    if end > len(data):
        raise ValueError("Truncated Mach-O")
    commands = io.BytesIO()
    cursor, platform_count = 32, 0
    for _ in range(count):
        tag, length = struct.unpack_from("<II", data, cursor)
        if length < 8 or cursor + length > end:
            raise ValueError("Invalid Mach-O load command")
        command = data[cursor:cursor + length]
        if tag == 0x32:
            platform, = struct.unpack_from("<I", command, 8)
            if platform != PLATFORM_IOS:
                raise ValueError(f"Unexpected build-version platform {platform}")
            command = command[:8] + struct.pack("<I", PLATFORM_IOS_SIMULATOR) + command[12:]
            platform_count += 1
        if tag == 0x25:  # LC_VERSION_MIN_IPHONEOS
            minimum, sdk = struct.unpack_from("<II", command, 8)
            command = struct.pack("<6I", 0x32, 24, PLATFORM_IOS_SIMULATOR, minimum, sdk, 0)
            platform_count += 1
        if tag == 0x2C and struct.unpack_from("<I", command, 16)[0]:
            raise ValueError("An encrypted Mach-O cannot be validated using this simulator")
        commands.write(command)
        cursor += length
    if cursor != end or platform_count != 1:
        raise ValueError(f"Expected one iOS platform load command, found {platform_count}")
    encoded = commands.getvalue()
    new_end = 32 + len(encoded)
    if new_end > len(data) or any(data[end:new_end]):
        raise ValueError("No load-command padding for the simulator platform command")
    result = bytearray(data)
    struct.pack_into("<I", result, 20, len(encoded))
    result[32:new_end] = encoded
    return result


def prepare(ipa, destination):
    with ipa.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != V4_DIGEST:
            raise ValueError("The input does not match the pinned Noteful V4 IPA")
    destination.mkdir()
    with zipfile.ZipFile(ipa) as source:
        for item in source.infolist():
            if not item.filename.startswith(APP) or item.is_dir():
                continue
            relative = Path(item.filename[len(APP):])
            if relative.is_absolute() or ".." in relative.parts:
                raise ValueError("Invalid archive path")
            if stat.S_ISLNK(item.external_attr >> 16):
                raise ValueError("An unexpected archive symlink was present")
            output = destination / relative
            output.parent.mkdir(parents=True, exist_ok=True)
            data = source.read(item)
            if data[:4] in (THIN64, FAT32, FAT64):
                data = simulator_macho(data)
                output.write_bytes(data)
                output.chmod(0o755)
                print(f"Prepared {relative}")
            elif relative.name == "Info.plist":
                plist = plistlib.loads(data)
                if "CFBundleSupportedPlatforms" in plist:
                    plist["CFBundleSupportedPlatforms"] = ["iPhoneSimulator"]
                if "DTPlatformName" in plist:
                    plist["DTPlatformName"] = "iphonesimulator"
                output.write_bytes(plistlib.dumps(plist))
            else:
                output.write_bytes(data)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    prepare(args.ipa, args.destination)
