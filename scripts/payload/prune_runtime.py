#!/usr/bin/env python3
"""Prune the bundled Mono BCL payload (D5).

The runtime payload in `hap/entry/src/main/resources/rawfile/wpr_runtime` ships
with the HAP. A stock Mono BCL dump contains many assemblies that a Windows
Phone XNA game never loads (ASP.NET, WinForms, WCF, Entity Framework, the C#
compiler, build tasks, ...). Shipping them inflates the HAP, slows down the
first-launch unpack and increases the on-device runtime copy.

This script keeps an explicit allow-list of assemblies required by the WPR
runtime (FNA + WPR.* + netstandard facades) plus the general-purpose BCL that
XNA games commonly reference, then removes everything else. The removed set is
printed (and can be written to a manifest) for the record.

Usage:
    python scripts/payload/prune_runtime.py            # dry run (report only)
    python scripts/payload/prune_runtime.py --apply    # delete non-kept files
    python scripts/payload/prune_runtime.py --manifest docs/payload-manifest.txt

The payload is versioned by scripts/gen_payload_version.py, so any change made
here automatically triggers a re-unpack on devices after the next build.
"""

import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_ROOT = os.path.normpath(
    os.path.join(HERE, "..", "..", "hap", "entry", "src", "main", "resources", "rawfile", "wpr_runtime")
)

# Assemblies needed by the runtime itself (FNA, WPR.*, Microsoft.Phone shim,
# Newtonsoft.Json, Mono.Cecil used by WPR.dll) — never remove these.
RUNTIME_REQUIRED = [
    "mscorlib.dll",
    "WPR.dll",
    "WPR.Common.dll",
    "WPR.Launcher.dll",
    "WPR.StandardCompability.dll",
    "WPR.WindowsCompability.dll",
    "WPR.XnaCompability.dll",
    "FNA.dll",
    "Microsoft.Phone.dll",
    "Microsoft.Xna.Framework.GamerServices.dll",
    "Microsoft.Devices.Sensors.dll",
    "Newtonsoft.Json.dll",
    "Mono.Cecil.dll",
    "Mono.Cecil.Rocks.dll",
    "ICSharpCode.SharpZipLib.dll",
    "Mono.Security.dll",
]

# General-purpose BCL that WP7/WP8 XNA games commonly reference (XML, imaging,
# numerics, compression, serialization, isolated storage support, codepages).
GAME_BCL = [
    "System.dll",
    "System.Core.dll",
    "System.Xml.dll",
    "System.Xml.Linq.dll",
    "System.Xml.Serialization.dll",
    "System.Drawing.dll",
    "System.Numerics.dll",
    "System.IO.Compression.dll",
    "System.IO.Compression.FileSystem.dll",
    "System.Data.dll",
    "System.Data.DataSetExtensions.dll",
    "System.Runtime.Serialization.dll",
    "System.Security.dll",
    "System.Transactions.dll",
    "System.Configuration.dll",
    "System.Dynamic.dll",
    "System.Device.dll",
    "System.EnterpriseServices.dll",
    "System.ServiceModel.Internals.dll",
    "Microsoft.CSharp.dll",
    "I18N.dll",
    "I18N.CJK.dll",
    "I18N.MidEast.dll",
    "I18N.Other.dll",
    "I18N.Rare.dll",
    "I18N.West.dll",
]

KEEP_TOP = set(RUNTIME_REQUIRED + GAME_BCL)

# Sub-directories copied verbatim (netstandard type-forwarding facades are
# tiny and resolved lazily, so the whole facade set stays).
KEEP_DIRS = {"Facades"}


def classify(root):
    keep, drop = [], []
    for name in sorted(os.listdir(root)):
        path = os.path.join(root, name)
        if os.path.isdir(path):
            if name in KEEP_DIRS:
                keep.append(name + "/")
            else:
                for sub in sorted(os.listdir(path)):
                    drop.append(name + "/" + sub)
            continue
        if name in KEEP_TOP:
            keep.append(name)
        else:
            drop.append(name)
    return keep, drop


def size_of(root, entries):
    total = 0
    for e in entries:
        p = os.path.join(root, e)
        if os.path.isdir(p):
            for dp, _, fs in os.walk(p):
                for f in fs:
                    total += os.path.getsize(os.path.join(dp, f))
        elif os.path.exists(p):
            total += os.path.getsize(p)
    return total


def closure_warnings(root, keep):
    """Report kept assemblies whose AssemblyRef target is not kept."""
    try:
        import dnfile  # type: ignore
    except Exception:
        return []
    kept = {k[:-4].lower() for k in keep if k.endswith(".dll")}
    kept_facades = set()
    fac = os.path.join(root, "Facades")
    if os.path.isdir(fac):
        kept_facades = {f[:-4].lower() for f in os.listdir(fac) if f.endswith(".dll")}
    warnings = []
    for k in keep:
        if not k.endswith(".dll"):
            continue
        try:
            pe = dnfile.dnPE(os.path.join(root, k))
            refs = [str(r.Name) for r in (pe.net.mdtables.AssemblyRef.rows or [])]
        except Exception as exc:  # pragma: no cover - defensive
            warnings.append(f"{k}: unreadable ({exc})")
            continue
        for r in refs:
            if r.lower() not in kept and r.lower() not in kept_facades:
                warnings.append(f"{k} -> {r} (not in keep list)")
    return warnings


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", default=DEFAULT_ROOT, help="wpr_runtime directory")
    ap.add_argument("--apply", action="store_true", help="delete non-kept entries")
    ap.add_argument("--manifest", help="write kept/removed manifest to this file")
    ap.add_argument("--check-closure", action="store_true", help="verify AssemblyRef closure of kept set")
    args = ap.parse_args()

    root = os.path.abspath(args.root)
    if not os.path.isdir(root):
        print("payload root not found:", root, file=sys.stderr)
        return 2

    keep, drop = classify(root)
    before = size_of(root, keep + drop)
    after = size_of(root, keep)
    print(f"payload root : {root}")
    print(f"entries      : keep {len(keep)}, drop {len(drop)}")
    print(f"size         : {before / 1048576:.2f} MB -> {after / 1048576:.2f} MB "
          f"(saved {(before - after) / 1048576:.2f} MB)")

    if args.check_closure:
        warns = closure_warnings(root, keep)
        print(f"closure      : {len(warns)} warning(s)")
        for w in warns:
            print("  !", w)

    if args.manifest:
        with open(args.manifest, "w", encoding="utf-8", newline="\n") as f:
            f.write("# WPR runtime payload manifest (generated by scripts/payload/prune_runtime.py)\n")
            f.write(f"# size: {after / 1048576:.2f} MB kept / {before / 1048576:.2f} MB before pruning\n\n")
            f.write("[kept]\n")
            for e in keep:
                f.write(e + "\n")
            f.write("\n[removed]\n")
            for e in drop:
                f.write(e + "\n")
        print("manifest written:", args.manifest)

    if args.apply and drop:
        for e in drop:
            p = os.path.join(root, e)
            if os.path.isdir(p):
                for sub in os.listdir(p):
                    os.remove(os.path.join(p, sub))
                os.rmdir(p)
            elif os.path.exists(p):
                os.remove(p)
        print(f"removed {len(drop)} entries")
    elif not args.apply:
        print("dry run only (pass --apply to delete)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
