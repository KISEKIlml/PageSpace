#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cache="${TMPBUILD:-$(getconf DARWIN_USER_CACHE_DIR)/org.pagespace.editor}"
out="${1:-$cache/PageSpace/Release}"
scratch="$cache/release"
mkdir -p "$out" "$cache"
swift build -c release --scratch-path "$scratch"
bin="$(swift build -c release --scratch-path "$scratch" --show-bin-path)/PageSpace"
# Stage a complete, signed bundle before replacing an earlier build. This
# prevents obsolete resources and extended attributes from leaking into it.
stage="$(mktemp -d "$cache/Package.XXXXXXXX")"
trap '/usr/bin/python3 -c "import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)" "$stage"' EXIT
mkdir "$stage/PageSpace.iconset"
swift Tools/Icon.swift "$stage/PageSpace.iconset"
app="$stage/页间.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
iconutil -c icns -o "$app/Contents/Resources/PageSpace.icns" "$stage/PageSpace.iconset"
cp -X Tools/Info.plist "$app/Contents/Info.plist"
if [[ -z "${PAGESPACE_MAC_BUNDLE_ID:-}" && -f Local.xcconfig ]]; then
  PAGESPACE_MAC_BUNDLE_ID="$(awk -F= '/^[[:space:]]*PAGESPACE_MAC_BUNDLE_ID[[:space:]]*=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }' Local.xcconfig)"
fi
if [[ -n "${PAGESPACE_MAC_BUNDLE_ID:-}" ]]; then
  plutil -replace CFBundleIdentifier -string "$PAGESPACE_MAC_BUNDLE_ID" "$app/Contents/Info.plist"
fi
cp -X "$bin" "$app/Contents/MacOS/PageSpace"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
swift Tools/InstallBuild.swift "$app" "$out/页间.app"
codesign --verify --strict --verbose=2 "$out/页间.app"
echo "$out/页间.app"
