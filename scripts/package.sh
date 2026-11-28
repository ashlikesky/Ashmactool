#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
output_root="${ASHMACTOOL_OUTPUT_DIR:-$project_root/dist}"
app_bundle="$output_root/AshKit.app"
cd "$project_root"
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo build --release --locked
build_root="${CARGO_TARGET_DIR:-$project_root/target}"
binary="$build_root/release/ashmactool"
icon_work="$(mktemp -d "${TMPDIR:-/tmp}/ashmactool-icon.XXXXXX")"
trap 'rm -rf "$icon_work"' EXIT
iconset="$icon_work/AppIcon.iconset"
mkdir -p "$iconset" "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app_bundle/Contents/Resources/AppIcon.icns"
cp "$binary" "$app_bundle/Contents/MacOS/ashmactool"
cp LICENSE THIRD_PARTY_NOTICES.md "$app_bundle/Contents/Resources/"
cp -R licenses "$app_bundle/Contents/Resources/"
cat > "$app_bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.ashlikesky.ashmactool</string>
<key>CFBundleName</key><string>AshKit</string>
<key>CFBundleDisplayName</key><string>AshKit</string>
<key>CFBundleExecutable</key><string>ashmactool</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.8.5</string>
<key>CFBundleVersion</key><string>23</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocationUsageDescription</key><string>用于显示附近 Wi-Fi 的名称，并连接你选择的网络。</string>
<key>NSLocationWhenInUseUsageDescription</key><string>用于显示附近 Wi-Fi 的名称，并连接你选择的网络。</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>用于判断是否有蓝牙设备连接，并在菜单栏显示蓝色圆点。不扫描、不配对或连接设备，也不读取键鼠输入。</string>
<key>NSHumanReadableCopyright</key><string>Copyright 2026 Ashmactool contributors. MIT license. Cursor API origins: Mousecape / CGSInternal. See bundled notices.</string>
</dict></plist>
PLIST
codesign --force --sign - --identifier com.ashlikesky.ashmactool --timestamp=none "$app_bundle"
codesign --verify --deep --strict "$app_bundle"
ditto -c -k --sequesterRsrc --keepParent "$app_bundle" "$icon_work/AshKit.zip"
mv "$icon_work/AshKit.zip" "$output_root/AshKit-macOS-$(uname -m).zip"
printf 'Built: %s\n' "$app_bundle"
du -sh "$app_bundle" "$output_root/AshKit-macOS-$(uname -m).zip"
