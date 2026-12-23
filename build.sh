#!/bin/sh
# Builds build/Unprompted.app. "./build.sh install" also copies it to /Applications.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/Unprompted.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Unprompted "$APP/Contents/MacOS/Unprompted"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
ID=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')
codesign --force --options runtime --sign "${ID:--}" "$APP"
echo "Built $APP (signed: ${ID:-ad hoc})"
if [ "$1" = "install" ]; then
  osascript -e 'tell application id "com.nativelyhuman.unprompted" to quit' 2>/dev/null || true
  rm -rf /Applications/Unprompted.app
  cp -R "$APP" /Applications/Unprompted.app
  echo "Installed /Applications/Unprompted.app"
fi
