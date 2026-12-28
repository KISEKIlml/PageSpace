#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
umask 077
case "${1:-}" in
  --check|--build-only|"") ;;
  *) echo "用法：$0 [--check | --build-only]" >&2; exit 2 ;;
esac
out="${TMPBUILD:-$(getconf DARWIN_USER_CACHE_DIR)/org.pagespace.editor}/iPad"
mkdir -p "$out"
project=(-project YejianPad.xcodeproj -scheme YejianPad -configuration Release -derivedDataPath "$out/BuildData")
app="$out/BuildData/Build/Products/Release-iphoneos/YejianPad.app"
build() {
  if ! xcrun xcodebuild "${project[@]}" "$@" build >"$out/xcode.log" 2>&1; then
    grep -i 'error:' "$out/xcode.log" | tail -10 || true
    echo "构建日志在 $out/xcode.log" >&2
    exit 1
  fi
}
if [[ "${1:-}" == "--check" ]]; then
  build -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  plutil -lint "$app/Info.plist"
  test -x "$app/YejianPad"
  echo "iPad 设备版已编译，未签名或安装。"
  exit 0
fi

signing=(CODE_SIGN_STYLE=Automatic)
if [[ -n "${PAGESPACE_TEAM_ID:-}" ]]; then signing+=("DEVELOPMENT_TEAM=$PAGESPACE_TEAM_ID"); fi
if [[ -n "${PAGESPACE_PAD_BUNDLE_ID:-}" ]]; then signing+=("PRODUCT_BUNDLE_IDENTIFIER=$PAGESPACE_PAD_BUNDLE_ID"); fi
settings="$(xcrun xcodebuild "${project[@]}" -destination 'generic/platform=iOS' "${signing[@]}" -showBuildSettings)"
team="$(awk '/^[[:space:]]*DEVELOPMENT_TEAM = / {print $3; exit}' <<<"$settings")"
bundle="$(awk '/^[[:space:]]*PRODUCT_BUNDLE_IDENTIFIER = / {print $3; exit}' <<<"$settings")"
if [[ -z "$team" || -z "$bundle" || "$bundle" == "org.pagespace.editor.pad" ]]; then
  echo "请按 README 配置自己的开发团队和唯一的 Bundle ID。只检查编译请使用 --check。" >&2
  exit 2
fi

echo "正在识别已连接的 iPad …"
devices="$(mktemp "$out/devices.XXXXXXXX")"
trap 'unlink "$devices" 2>/dev/null || true' EXIT
xcrun devicectl list devices --timeout 20 --json-output "$devices" >/dev/null
device="$(/usr/bin/python3 - "$devices" <<'PY'
import json, sys
items = json.load(open(sys.argv[1]))["result"]["devices"]
pads = [d for d in items if d.get("hardwareProperties", {}).get("deviceType") == "iPad"
        and d.get("connectionProperties", {}).get("pairingState") == "paired"]
connected = [d for d in pads if d["connectionProperties"].get("tunnelState") == "connected"]
if len(connected) == 1:
    pads = connected
if len(pads) != 1:
    sys.exit("请仅连接一台配对的 iPad，解锁并确认 Xcode 能识别它。")
print(pads[0]["hardwareProperties"]["udid"])
PY
)"
build -destination "id=$device" "${signing[@]}" -allowProvisioningUpdates -allowProvisioningDeviceRegistration
codesign --verify --deep --strict "$app"
security cms -D -i "$app/embedded.mobileprovision" | /usr/bin/python3 -c 'import sys,plistlib,datetime; expiry=plistlib.loads(sys.stdin.buffer.read())["ExpirationDate"]; print("开发签名截止",expiry.replace(tzinfo=datetime.timezone.utc).astimezone().isoformat())'
if [[ "${1:-}" == "--build-only" ]]; then exit 0; fi
echo "正在安装已签名的页间。使用相同的开发团队和 Bundle ID 才能更新原应用。"
xcrun devicectl device install app --device "$device" --timeout 120 "$app"
echo "安装完成。"
