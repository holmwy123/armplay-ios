#!/bin/bash
# wrap.sh <dylib> <FrameworkName> <out dir>: an iOS app can only embed a dylib inside a .framework folder
set -euo pipefail
DYLIB="$1"; NAME="$2"; OUT="$3"
F="$OUT/$NAME.framework"; rm -rf "$F"; mkdir -p "$F"
cp "$DYLIB" "$F/$NAME"
install_name_tool -id "@rpath/$NAME.framework/$NAME" "$F/$NAME"
ID=$(echo "$NAME" | tr 'A-Z_' 'a-z-')
cat > "$F/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>com.armplay.core.$ID</string>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>15.0</string>
<key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict></plist>
PL
file "$F/$NAME"; lipo -info "$F/$NAME"
