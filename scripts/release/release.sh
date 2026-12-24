#!/usr/bin/env bash
# G6: one-command local release gate.
#
# Usage:
#   scripts/release/release.sh <version> [--no-push]
# Example:
#   scripts/release/release.sh 0.2.0
#
# Requires:
#   - HarmonyOS SDK / DevEco Studio (hvigorw, hdc optional) and JDK, as for a
#     normal build (see README "构建 HAP").
#   - WPR_SIGNING_PROFILE: path to a JSON file containing the signingConfigs
#     array (the same shape as build-profile.json5 -> app.signingConfigs).
#     Signing material is NEVER committed to the repository.
#   - gh CLI authenticated for GitHub release upload (optional, skipped with
#     --no-push).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
VERSION="${1:-}"
NO_PUSH=0
[ "${2:-}" = "--no-push" ] && NO_PUSH=1
[ -n "$VERSION" ] || { echo "usage: $0 <version> [--no-push]" >&2; exit 1; }

cd "$ROOT"
echo "== 1/7 verify generated files =="
python3 scripts/gen_payload_version.py --check
[ -f hap/entry/src/main/ets/common/BuildInfo.ets ] || python3 scripts/release/bump_version.py "$VERSION"

echo "== 2/7 bump version to $VERSION =="
CUR=$(python3 scripts/release/bump_version.py --print | python3 -c "import json,sys; print(json.load(sys.stdin)['versionName'])")
if [ "$CUR" != "$VERSION" ]; then
  python3 scripts/release/bump_version.py "$VERSION"
fi
VC=$(python3 scripts/release/bump_version.py --print | python3 -c "import json,sys; print(json.load(sys.stdin)['versionCode'])")

echo "== 3/7 unit tests =="
bash tests/unit/run.sh

echo "== 4/7 build release HAP =="
[ -f "$ROOT/hap/build-profile.json5" ] || { echo "missing hap/build-profile.json5" >&2; exit 1; }
cp hap/build-profile.json5 /tmp/wpr-build-profile.json5.release.bak
cleanup() { cp /tmp/wpr-build-profile.json5.release.bak "$ROOT/hap/build-profile.json5"; }
trap cleanup EXIT
if [ -n "${WPR_SIGNING_PROFILE:-}" ] && [ -f "${WPR_SIGNING_PROFILE}" ]; then
  python3 - "$WPR_SIGNING_PROFILE" <<'PY'
import json, sys
p = json.load(open('hap/build-profile.json5', encoding='utf-8'))
d = json.load(open(sys.argv[1], encoding='utf-8'))
p['app']['signingConfigs'] = d.get('signingConfigs', d if isinstance(d, list) else [])
open('hap/build-profile.json5', 'w', encoding='utf-8').write(json.dumps(p, ensure_ascii=False, indent=2))
PY
  echo "using signing config from $WPR_SIGNING_PROFILE"
else
  echo "WPR_SIGNING_PROFILE not set: building unsigned HAP (signingConfigs stays empty)"
fi
( cd hap && "${HVIGORW:-hvigorw}" assembleHap --mode module -p product=default -p buildMode=release --no-daemon )
HAP=$(ls hap/entry/build/default/outputs/default/*-signed.hap 2>/dev/null | head -1 || true)
[ -n "$HAP" ] || HAP=$(ls hap/entry/build/default/outputs/default/*.hap | head -1)
mkdir -p dist
cp "$HAP" "dist/wpr-harmony-v${VERSION}.hap"
( cd dist && sha256sum "wpr-harmony-v${VERSION}.hap" > "wpr-harmony-v${VERSION}.hap.sha256" )
echo "artifact: dist/wpr-harmony-v${VERSION}.hap (versionCode $VC)"

echo "== 5/7 git commit + tag =="
git add -A
if ! git diff --cached --quiet; then
  git commit -m "release: v${VERSION}"
fi
if [ "$NO_PUSH" = "0" ]; then
  git tag -a "v${VERSION}" -m "WPR for HarmonyOS v${VERSION}" || true
  git push origin main
  git push origin "v${VERSION}"
fi

echo "== 6/7 GitHub release draft =="
if [ "$NO_PUSH" = "0" ] && command -v gh >/dev/null 2>&1; then
  NOTES="$(python3 - <<'PY'
import re
txt = open('docs/CHANGELOG.md', encoding='utf-8').read()
m = re.search(r'## \[[^\]]+\][^\n]*\n(.*?)(?=\n## \[|\Z)', txt, re.S)
print((m.group(0) if m else txt).strip())
PY
)"
  gh release create "v${VERSION}" dist/wpr-harmony-v${VERSION}.hap dist/wpr-harmony-v${VERSION}.hap.sha256 \
    --title "WPR for HarmonyOS v${VERSION}" --notes "$NOTES" --draft
else
  echo "skipped (no-push or gh not installed)"
fi

echo "== 7/7 done =="
echo "版本三处一致：app.json5=$(python3 scripts/release/bump_version.py --print) / tag=v${VERSION} / dist/wpr-harmony-v${VERSION}.hap"
