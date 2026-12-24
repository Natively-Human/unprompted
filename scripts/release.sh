#!/bin/sh
# Publishes the current commit as a release that every installed copy picks up within the hour:
# tests, build, Developer ID signature, Apple notarization, then a GitHub release holding
# Unprompted.zip and latest.json (the manifest the app's updater reads).
#
# Needs: a "Developer ID Application" identity in the keychain, the GitHub CLI signed in, and a
# notarytool keychain profile named in NOTARY_PROFILE or in `git config unprompted.notaryProfile`
# (make one with: xcrun notarytool store-credentials <name>).
# The pre-push hook in scripts/hooks runs this after every push to main.
set -eu
cd "$(dirname "$0")/.."
REPO=Natively-Human/unprompted
PROFILE="${NOTARY_PROFILE:-$(git config unprompted.notaryProfile || true)}"
[ -n "$PROFILE" ] || { echo "release: no notary profile (NOTARY_PROFILE or git config unprompted.notaryProfile)" >&2; exit 2; }
[ -z "$(git status --porcelain)" ] || { echo "release: the working tree has uncommitted changes" >&2; exit 2; }

swift test
./build.sh
APP=build/Unprompted.app
codesign -dv "$APP" 2>&1 | grep -q "Authority=Developer ID Application" || codesign -dvv "$APP" 2>&1 | grep -q "Developer ID Application" \
  || { echo "release: the build is not signed with a Developer ID" >&2; exit 2; }
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
TAG="v$VERSION"
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then echo "release: $TAG is already published"; exit 0; fi

rm -f build/notarize.zip build/Unprompted.zip build/latest.json
ditto -c -k --keepParent "$APP" build/notarize.zip
xcrun notarytool submit build/notarize.zip --keychain-profile "$PROFILE" --wait --timeout 30m
xcrun stapler staple "$APP"
spctl -a -t exec "$APP"
rm -f build/notarize.zip
ditto -c -k --keepParent "$APP" build/Unprompted.zip   # zipped after stapling, so the ticket travels with it
SHA=$(shasum -a 256 build/Unprompted.zip | cut -d' ' -f1)
printf '{"build": %s, "version": "%s", "url": "https://github.com/%s/releases/download/%s/Unprompted.zip", "sha256": "%s"}\n' \
  "$BUILD" "$VERSION" "$REPO" "$TAG" "$SHA" > build/latest.json
gh release create "$TAG" build/Unprompted.zip build/latest.json --repo "$REPO" --target "$(git rev-parse HEAD)" \
  --title "Unprompted $VERSION" --notes "$(git log -1 --format=%s)" --latest
echo "release: $TAG published"
