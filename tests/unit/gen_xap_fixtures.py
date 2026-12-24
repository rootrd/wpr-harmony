#!/usr/bin/env python3
"""Generates valid/invalid XAP fixtures for test_xap_validate (no real game data)."""
import io, os, sys, zipfile

OUT = sys.argv[1] if len(sys.argv) > 1 else "build/fixtures"
os.makedirs(OUT, exist_ok=True)

WMAPP = '''<?xml version="1.0" encoding="utf-8"?>
<Deployment xmlns="http://schemas.microsoft.com/windowsphone/2011/10/Deployment">
  <App ProductID="{11111111-2222-3333-4444-555555555555}" Title="WPR TestGame" RuntimeType="XNA" Version="1.0.0.0" Genre="Apps/Games" Author="WPRTest" Publisher="WPRTest" Description="unit test fixture">
  </App>
</Deployment>
'''
APPM = '''<Deployment xmlns="http://schemas.microsoft.com/client/2007/deployment" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" EntryPointAssembly="Game1" EntryPointType="Game1.Game1" RuntimeVersion="4.0.30319.0">
  <Deployment.Parts>
    <AssemblyPart x:Name="Game1" Source="Game1.dll" />
    <AssemblyPart x:Name="Game1.Content" Source="Content/Content.dll" />
  </Deployment.Parts>
</Deployment>
'''
BASE = [
    ("WMAppManifest.xml", WMAPP.encode("utf-8")),
    ("AppManifest.xaml", APPM.encode("utf-8")),
    ("Game1.dll", b"MZ" + b"\x00" * 254),
    ("Content/Content.dll", b"MZ" + b"\x00" * 126),
    ("Content/Texture.xnb", b"XNB" + b"\x00" * 61),
]

def write(name, items, method=zipfile.ZIP_DEFLATED):
    path = os.path.join(OUT, name)
    with zipfile.ZipFile(path, "w", method) as z:
        for n, data in items:
            z.writestr(n, data)
    return path

def variant(name, wm=WMAPP, app=APPM, drop=(), extra=()):
    items = []
    for n, d in BASE:
        if n in drop:
            continue
        if n == "WMAppManifest.xml":
            d = wm.encode("utf-8")
        elif n == "AppManifest.xaml":
            d = app.encode("utf-8")
        items.append((n, d))
    items.extend(extra)
    return write(name, items)

# --- valid variants ---
write("valid.xap", BASE)
variant("valid_lower_rt.xap", wm=WMAPP.replace('RuntimeType="XNA"', 'RuntimeType="xna"'))
variant("valid_dotslash.xap", app=APPM.replace('Source="Game1.dll"', 'Source="./Game1.dll"'))

# --- archive-level failures ---
open(os.path.join(OUT, "empty.xap"), "wb").write(b"")
write("empty_zip.xap", [])
open(os.path.join(OUT, "notzip.xap"), "wb").write(b"not a zip archive\n" * 8)
raw = open(os.path.join(OUT, "valid.xap"), "rb").read()
open(os.path.join(OUT, "trunc.xap"), "wb").write(raw[: len(raw) // 2])
open(os.path.join(OUT, "drm_pre.xap"), "wb").write(bytes([0x50, 0x52, 0x45, 0x07]) + bytes(48))
variant("drm_signed.xap", extra=[("WMAppPRHeader.xml", b'<WRMHEADER xmlns="http://schemas.microsoft.com/DRM/2007/03/PlayReadyHeader" version="4.0.0.0"/>')])

def patch_encrypted_flag():
    b = bytearray(open(os.path.join(OUT, "valid.xap"), "rb").read())
    loc = b.find(b"PK\x03\x04")
    cen = b.find(b"PK\x01\x02")
    assert loc >= 0 and cen >= 0
    b[loc + 6] |= 1
    b[cen + 8] |= 1
    open(os.path.join(OUT, "zipenc.xap"), "wb").write(bytes(b))
patch_encrypted_flag()

def corrupt_entry(entry_name):
    """Flip bytes inside the compressed data of one local entry so inflate fails."""
    path = os.path.join(OUT, "valid.xap")
    b = bytearray(open(path, "rb").read())
    pos = 0
    while True:
        lh = b.find(b"PK\x03\x04", pos)
        if lh < 0:
            raise SystemExit("entry not found: " + entry_name)
        nlen = int.from_bytes(b[lh + 26:lh + 28], "little")
        elen = int.from_bytes(b[lh + 28:lh + 30], "little")
        name = bytes(b[lh + 30:lh + 30 + nlen]).decode("utf-8")
        if name == entry_name:
            start = lh + 30 + nlen + elen
            b[start] ^= 0xFF
            b[start + 1] ^= 0xFF
            break
        pos = lh + 4
    open(os.path.join(OUT, "manifest_corrupt.xap"), "wb").write(bytes(b))
corrupt_entry("WMAppManifest.xml")

# --- manifest semantic failures ---
variant("silverlight.xap", wm=WMAPP.replace('RuntimeType="XNA"', 'RuntimeType="Silverlight"'))
variant("unsupported_rt.xap", wm=WMAPP.replace('RuntimeType="XNA"', 'RuntimeType="WinRT"'))
variant("noruntime.xap", wm=WMAPP.replace(' RuntimeType="XNA"', ""))
variant("notitle.xap", wm=WMAPP.replace(' Title="WPR TestGame"', ""))
variant("no_productid.xap", wm=WMAPP.replace(' ProductID="{11111111-2222-3333-4444-555555555555}"', ""))
variant("badpid.xap", wm=WMAPP.replace('ProductID="{11111111-2222-3333-4444-555555555555}"', 'ProductID="{../evil}"'))
variant("no_wmapp.xap", drop=("WMAppManifest.xml",))
variant("no_appmanifest.xap", drop=("AppManifest.xaml",))
variant("no_entrytype.xap", app=APPM.replace(' EntryPointType="Game1.Game1"', ""))
variant("no_entryasm.xap", app=APPM.replace(' EntryPointAssembly="Game1"', ""))
variant("no_parts.xap", app=APPM.split("<Deployment.Parts>")[0] + "</Deployment>\n")
variant("entry_not_listed.xap", app=APPM.replace('EntryPointAssembly="Game1"', 'EntryPointAssembly="MissingGame"'))
variant("entry_file_missing.xap", drop=("Game1.dll",))

# --- F2 security hardening fixtures ---
# Path traversal / absolute path / duplicate / case-colliding / zip bomb / huge entry count.
write("traversal.xap", BASE + [("../evil.txt", b"evil")])
write("abs_path.xap", BASE + [("/etc/evil.txt", b"evil")])
write("dup_names.xap", BASE + [("Game1.dll", b"MZ" + b"\x00" * 254)])
write("case_collision.xap", BASE + [("game1.dll", b"MZ" + b"\x00" * 254)])
write("zipbomb.xap", BASE + [("bomb.bin", b"\x00" * (2 * 1024 * 1024))])
write("too_many.xap", BASE + [("pad/f%05d.txt" % i, b"x") for i in range(20005)])

def raw_zip(entries):
    """Builds a minimal stored ZIP manually so we can use arbitrary name bytes."""
    import binascii, struct
    out = bytearray(); central = bytearray()
    for name, data in entries:
        crc = binascii.crc32(data) & 0xffffffff
        lh_off = len(out)
        out += struct.pack("<IHHHHHIIIHH", 0x04034b50, 20, 0, 0, 0, 0, crc,
                           len(data), len(data), len(name), 0) + name + data
        central += struct.pack("<IHHHHHHIIIHHHHHII", 0x02014b50, 20, 20, 0, 0, 0, 0,
                               crc, len(data), len(data), len(name), 0, 0, 0, 0, 0, lh_off) + name
    cd_off = len(out)
    out += central
    out += struct.pack("<IHHHHIIH", 0x06054b50, 0, 0,
                       len(entries), len(entries), len(central), cd_off, 0)
    return bytes(out)

bad = [(b"WMAppManifest.xml", WMAPP.encode("utf-8")),
       (b"AppManifest.xaml", APPM.encode("utf-8")),
       (b"Game1.dll", b"MZ" + b"\x00" * 254),
       (b"Content/Content.dll", b"MZ" + b"\x00" * 126),
       (b"bad\xff\xfe.txt", b"x")]
open(os.path.join(OUT, "bad_utf8_name.xap"), "wb").write(raw_zip(bad))
print("fixtures written to", OUT)
