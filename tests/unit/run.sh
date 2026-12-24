#!/usr/bin/env bash
# Host unit tests for XAP import validation (C2). Needs g++ with C++17 and zlib.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BUILD="${BUILD:-$HERE/build}"
mkdir -p "$BUILD"
python3 "$HERE/gen_xap_fixtures.py" "$BUILD/fixtures" >/dev/null
g++ -std=c++17 -O1 -pthread -I"$HERE/shims" -I"$ROOT/hap/entry/src/main/cpp" \
  "$HERE/test_xap_validate.cpp" "$ROOT/hap/entry/src/main/cpp/zip_reader.cpp" \
  -lz -o "$BUILD/test_xap_validate"
python3 "$HERE/compare_results.py" "$BUILD"
g++ -std=c++17 -O1 -pthread -I"$HERE/shims" -I"$ROOT/hap/entry/src/main/cpp" \
  "$HERE/test_zip_safety.cpp" "$ROOT/hap/entry/src/main/cpp/zip_reader.cpp" \
  -lz -o "$BUILD/test_zip_safety"
"$BUILD/test_zip_safety" "$BUILD/fixtures/valid.xap" "$BUILD/scratch_zip"
