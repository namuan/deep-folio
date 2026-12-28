#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

if ! command -v jq >/dev/null 2>&1; then
    printf '%s\n' 'jq is required to identify the paired physical device.' >&2
    exit 1
fi

device_ids=$(xcrun devicectl list devices --json-output - 2>/dev/null | jq -r '.result.devices[] | select(.visibilityClass == "default" and .connectionProperties.pairingState == "paired") | .hardwareProperties.udid')

if [[ -z "$device_ids" ]]; then
    printf '%s\n' 'No paired physical device found. Connect and unlock the iPhone, then try again.' >&2
    exit 1
fi

if [[ "$device_ids" == *$'\n'* ]]; then
    printf '%s\n' 'Multiple paired physical devices found; disconnect extras and try again.' >&2
    exit 1
fi

mkdir -p .build
archive="$PWD/.build/PhysicalReflow.logarchive"
if [[ -e "$archive" ]]; then
    archive="$PWD/.build/PhysicalReflow-$(date +%Y%m%d-%H%M%S).logarchive"
fi

filtered_logs="${archive%.logarchive}.txt"
printf '%s\n' 'Collecting the last 30 minutes of device logs. macOS may ask for your password.'
sudo log collect --device-udid "$device_ids" --last 30m --output "$archive"
log show --archive "$archive" --predicate 'subsystem == "app.deepfolio.reader"' --style compact --info --debug > "$filtered_logs"
printf 'Saved filtered Deep Folio diagnostics to %s\n' "$filtered_logs"
printf 'The unfiltered device archive remains local at %s\n' "$archive"
