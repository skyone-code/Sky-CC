#!/bin/zsh
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
APP="$DIR/TrialCenterTest.app"
BIN="$APP/Contents/MacOS/TrialCenterTest"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$DIR/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

swiftc -Onone -parse-as-library -swift-version 5 \
  -target x86_64-apple-macosx15.0 \
  -module-cache-path /tmp/mcmodcache-trialtest \
  -o "$BIN" \
  "$ROOT/Sources/SkyCC/MacOS27TrialView.swift" \
  "$DIR/main.swift" \
  -framework SwiftUI -framework AppKit

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "built: $APP"