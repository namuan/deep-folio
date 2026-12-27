#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
target=${1:-iPhone 18 Pro Max}
derived="$PWD/.build/simulator"
app="$derived/Build/Products/Debug-iphonesimulator/DeepFolio.app"

udid=$(xcrun simctl list devices available | awk -v target="$target" '
    /^    iPhone / {
        id = $(NF-1)
        gsub(/[()]/, "", id)
        if (id == target || index($0, "    " target " (") == 1) selected = id
    }
    END { print selected }
')

if [[ -z "$udid" ]]; then
    echo "No available iPhone simulator matches: $target" >&2
    echo 'Run xcrun simctl list devices available and pass an iPhone name or UDID.' >&2
    exit 1
fi

echo "Starting ${target}..."
xcrun simctl bootstatus "$udid" -b
developer=${DEVELOPER_DIR:-$(xcode-select -p)}
if [[ -d "$developer/../Applications/DeviceHub.app" ]]; then
    open "$developer/../Applications/DeviceHub.app" --args -CurrentDeviceUDID "$udid"
else
    open "$developer/Applications/Simulator.app" --args -CurrentDeviceUDID "$udid"
fi

echo 'Building Deep Folio...'
xcodebuild build -quiet -project DeepFolio.xcodeproj -scheme DeepFolio \
    -configuration Debug -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$derived"

bundle_id=$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")
xcrun simctl install "$udid" "$app"
xcrun simctl launch --terminate-running-process "$udid" "$bundle_id"
