#!/bin/zsh
# Builds "360 Viewer.app" and installs it plus the "View in 360" Quick Action.
#   ./build.sh            build + install to ~/Applications + Quick Action
#   ./build.sh --default  ...and make it the default app for JPEG/TIFF/PNG/HEIC
set -euo pipefail
cd "$(dirname "$0")"

APP="build/360 Viewer.app"
DEST="$HOME/Applications/360 Viewer.app"
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"

echo "• compiling"
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
  -framework AppKit -framework SceneKit -framework Metal \
  Sources/main.swift -o "$APP/Contents/MacOS/Pano360"

echo "• icon"
swift make_icon.swift build/AppIcon.iconset >/dev/null
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP" >/dev/null 2>&1

echo "• installing to $DEST"
mkdir -p "$HOME/Applications"
rm -rf "$DEST" && cp -R "$APP" "$DEST"
"$LSREG" -u "$PWD/$APP" >/dev/null 2>&1 || true   # only the installed copy should handle files
"$LSREG" -f "$DEST"

echo "• Quick Action"
QA="$HOME/Library/Services/View in 360.workflow"
rm -rf "$QA" && cp -R "QuickAction/View in 360.workflow" "$QA"
/System/Library/CoreServices/pbs -update >/dev/null 2>&1 || true

if [[ "${1:-}" == "--default" ]]; then
  echo "• setting defaults"
  "$DEST/Contents/MacOS/Pano360" --make-default
fi
echo "done."
