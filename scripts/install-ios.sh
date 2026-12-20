#!/bin/sh
# Builds MacRemote, installs it on a connected iPhone, and launches it.
# Usage: scripts/install-ios.sh [device-id]
# Without an ID, the first available physical device is used. The iPhone must be unlocked.
set -eu

cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | grep 'physical' | grep -E 'available|connected' | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1)}"
if [ -z "$DEVICE" ]; then
    echo "No paired iPhone found. Connect and unlock it, then try again." >&2
    exit 1
fi

xcodebuild -project MacRemote.xcodeproj -scheme MacRemote -configuration Debug \
    -destination "id=$DEVICE" -derivedDataPath .build/DerivedData \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet build

APP=.build/DerivedData/Build/Products/Debug-iphoneos/MacRemote.app
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
