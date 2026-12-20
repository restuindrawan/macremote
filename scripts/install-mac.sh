#!/bin/sh
# Builds MacRemote Companion, installs it in /Applications, and opens it.
# Usage: scripts/install-mac.sh
# Running from /Applications lets Spotlight and Launchpad find it, and keeps Open at Login
# pointing at a stable location. Permissions carry over, since the signature doesn't change.
set -eu

cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

APP="MacRemote Companion.app"
BUILT=".build/DerivedData/Build/Products/Debug/$APP"
INSTALLED="/Applications/$APP"

xcodebuild -project MacRemote.xcodeproj -scheme MacRemoteCompanion -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath .build/DerivedData \
    -allowProvisioningUpdates -quiet build

pkill -f "$APP/Contents/MacOS/" || true
sleep 1

rm -rf "$INSTALLED"
ditto "$BUILT" "$INSTALLED"

# ditto keeps the build's folder date, which macOS uses to cache the app's icon.
# A fresh date makes Finder, Spotlight, and the menu pick up icon changes.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
touch "$INSTALLED"
"$LSREGISTER" -f "$INSTALLED"

# Forget the build copy so macOS opens the installed one.
"$LSREGISTER" -u "$BUILT" 2>/dev/null || true

open "$INSTALLED"
