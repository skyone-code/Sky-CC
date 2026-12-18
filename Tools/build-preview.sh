#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="/tmp/skycc-preview/SkyCC Preview.app"
rm -rf /tmp/skycc-preview && mkdir -p "$OUT/Contents/MacOS"
swiftc -O -parse-as-library -target x86_64-apple-macosx15.0 \
  -framework SwiftUI -framework AppKit -framework CoreImage \
  tools/SkyCCPreview.swift -o "$OUT/Contents/MacOS/SkyCC Preview"
cat > "$OUT/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.skycc.preview</string>
<key>CFBundleName</key><string>SkyCC Preview</string>
<key>CFBundleDisplayName</key><string>SkyCC Preview</string>
<key>CFBundleExecutable</key><string>SkyCC Preview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
codesign --force --sign - "$OUT" >/dev/null 2>&1 || true
echo "built: $OUT"
