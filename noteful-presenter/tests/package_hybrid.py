#!/usr/bin/env python3
"""Replace only the existing V4 renderer dylib, then verify every entry.
SideStore must re-sign the resulting package; this does not modify authentication.
"""
import argparse
import hashlib
import pathlib
import struct
import zipfile

V4_SHA = "60111c84b4d504dde97b55d1d8fa0ecfa0476ca772998d9075810312a9dd3d92"
TARGET = "Payload/Noteful.app/Frameworks/NFViewport.dylib"
def digest(data): return hashlib.sha256(data).hexdigest()
def file_sha(p):
    with open(p, "rb") as f: return hashlib.file_digest(f,"sha256").hexdigest()
def verify_dylib(data):
    if len(data)<32: raise ValueError("Invalid Mach-O")
    magic,cpu,subtype,kind,ncmds,sz,flags,reserved=struct.unpack_from("<8I",data)
    if magic!=0xfeedfacf or cpu!=0x0100000c or kind!=6: raise ValueError("Expected thin ARM64 MH_DYLIB")
    if ncmds>10000 or 32+sz>len(data): raise ValueError("Invalid load commands")
    off=32; install=None
    for _ in range(ncmds):
        cmd,size=struct.unpack_from("<II",data,off)
        if size<8 or off+size>32+sz: raise ValueError("Invalid load command")
        if cmd==0xd:
            nameoff=struct.unpack_from("<I",data,off+8)[0]
            if nameoff>=size: raise ValueError("Bad install name")
            install=data[off+nameoff:off+size].split(b"\0")[0]
        off+=size
    if install!=b"@rpath/NFViewport.dylib": raise ValueError(f"Unexpected install name: {install}")
def main():
    p=argparse.ArgumentParser()
    p.add_argument("v4",type=pathlib.Path);p.add_argument("dylib",type=pathlib.Path);p.add_argument("output",type=pathlib.Path)
    a=p.parse_args()
    if a.output.resolve() in (a.v4.resolve(),a.dylib.resolve()): raise ValueError("Never overwrite inputs")
    if file_sha(a.v4)!=V4_SHA: raise ValueError("V4 SHA mismatch")
    dylib=a.dylib.read_bytes();verify_dylib(dylib)
    try:
        with zipfile.ZipFile(a.v4) as source,zipfile.ZipFile(a.output,"w") as out:
            names=source.namelist()
            if len(names)!=len(set(names)) or names.count(TARGET)!=1: raise ValueError("Ambiguous archive entries")
            out.comment=source.comment
            for info in source.infolist(): out.writestr(info,dylib if info.filename==TARGET else source.read(info.filename))
        with zipfile.ZipFile(a.v4) as source,zipfile.ZipFile(a.output) as out:
            if source.namelist()!=out.namelist() or out.testzip() is not None: raise ValueError("Archive integrity failure")
            changed=[name for name in source.namelist() if digest(source.read(name))!=digest(out.read(name))]
            if changed!=[TARGET] or out.read(TARGET)!=dylib: raise ValueError(f"Unexpected changed entries: {changed}")
            print("Verified: only NFViewport.dylib differs; all other entry contents identical.")
        print("IPA SHA256",file_sha(a.output))
    except Exception:
        a.output.unlink(missing_ok=True);raise
if __name__=="__main__":main()
