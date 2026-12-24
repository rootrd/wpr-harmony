#!/usr/bin/env python3
"""Runs the compiled test driver on all fixtures and checks expected codes."""
import os, subprocess, sys

BIT = sys.argv[1]          # build dir
FIX = os.path.join(BIT, "fixtures")
EXE = os.path.join(BIT, "test_xap_validate")

EXPECT = {
    "valid.xap": "OK", "valid_lower_rt.xap": "OK", "valid_dotslash.xap": "OK",
    "empty.xap": "E_ZIP", "empty_zip.xap": "E_ZIP", "notzip.xap": "E_ZIP", "trunc.xap": "E_ZIP",
    "drm_pre.xap": "E_DRM", "drm_signed.xap": "E_DRM", "zipenc.xap": "E_ZIP_ENCRYPTED",
    "manifest_corrupt.xap": "E_MANIFEST_UNREADABLE",
    "silverlight.xap": "E_RUNTIME_SILVERLIGHT", "unsupported_rt.xap": "E_RUNTIME_UNSUPPORTED",
    "noruntime.xap": "E_NO_RUNTIME_TYPE", "notitle.xap": "E_NO_TITLE",
    "no_productid.xap": "E_NO_PRODUCTID", "badpid.xap": "E_BAD_PRODUCTID",
    "no_wmapp.xap": "E_NO_WMAPP", "no_appmanifest.xap": "E_NO_APPMANIFEST",
    "no_entrytype.xap": "E_NO_ENTRY", "no_entryasm.xap": "E_NO_ENTRY_ASSEMBLY",
    "no_parts.xap": "E_NO_ASSEMBLIES", "entry_not_listed.xap": "E_ENTRY_MISSING",
    "entry_file_missing.xap": "E_ENTRY_MISSING",
    "traversal.xap": "E_ZIP_UNSAFE", "abs_path.xap": "E_ZIP_UNSAFE",
    "dup_names.xap": "E_ZIP_UNSAFE", "case_collision.xap": "E_ZIP_UNSAFE",
    "zipbomb.xap": "E_ZIP_UNSAFE", "too_many.xap": "E_ZIP_UNSAFE",
    "bad_utf8_name.xap": "E_ZIP_UNSAFE",
}
paths = [os.path.join(FIX, n) for n in EXPECT]
out = subprocess.run([EXE, *paths], capture_output=True, text=True)
lines = out.stdout.strip().splitlines()
actual = {}
for line in lines:
    parts = line.split("\t")
    actual[os.path.basename(parts[0])] = (parts[1], parts[2] if len(parts) > 2 else "")
fails = 0
for name, want in EXPECT.items():
    got, info = actual.get(name, ("<missing>", ""))
    ok = got == want
    print(("PASS " if ok else "FAIL ") + f"{name:24s} want={want:20s} got={got:20s} {info[:60]}")
    fails += 0 if ok else 1
print(f"\n{len(EXPECT)-fails}/{len(EXPECT)} passed")
sys.exit(1 if fails else 0)
