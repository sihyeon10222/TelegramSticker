#!/bin/bash
# Builds Release for a connected iPhone, installs it over the existing app and opens it.
# Usage: bash Scripts/InstallDevice.sh [device name or UDID]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
BUNDLE_ID=com.sihyeon.TelegramSticker
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "$1" >&2; exit 1; }

xcrun devicectl list devices --quiet --timeout 15 --json-output "$WORK/devices.json" >/dev/null \
  || fail 'Could not list devices. Open Xcode once and try again.'

# Prints the UDID and name of the requested iPhone, or of the only one that is reachable.
SELECTED="$(/usr/bin/python3 - "$WORK/devices.json" "${1:-}" <<'PYTHON'
import json, sys

wanted = sys.argv[2]
phones = []
for device in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware, connection = device.get("hardwareProperties", {}), device.get("connectionProperties", {})
    # The list also contains booted simulators.
    if hardware.get("deviceType") != "iPhone" or hardware.get("reality") == "simulated" \
            or connection.get("tunnelState") == "unavailable":
        continue
    name = device.get("deviceProperties", {}).get("name", "iPhone")
    udid = hardware.get("udid") or device["identifier"]
    if wanted in ("", name, udid, device["identifier"]):
        phones.append((udid, name))
if not phones:
    sys.exit(f"No connected iPhone matches '{wanted}'." if wanted else "No iPhone is connected. Connect it by cable, unlock it and trust this Mac.")
if len(phones) > 1:
    sys.exit("Several iPhones are connected. Pass one of these: " + ", ".join(f"{name} ({udid})" for udid, name in phones))
print("\t".join(phones[0]))
PYTHON
)" || exit 1
DEVICE="${SELECTED%%$'\t'*}"
echo "Installing on ${SELECTED#*$'\t'}"

# Runs a step, keeps its log out of the way, and explains the usual cause of a failure.
step() {
  local title="$1"; shift
  echo "$title"
  if ! "$@" >"$WORK/step.log" 2>&1; then
    if grep -qiE 'be,? unlocked|unlock the device|is locked|was locked|passcode protected|\("?Locked"?\)' "$WORK/step.log"; then
      fail 'The iPhone is locked. Unlock it, keep it awake and run this again.'
    fi
    grep -E 'error:|ERROR' "$WORK/step.log" | sort -u | head -20 >&2 || tail -20 "$WORK/step.log" >&2
    fail "$title failed."
  fi
}

# Build for this iPhone, not generic/platform=iOS: a personal team's profile lists only
# the devices it was made for. Xcode needs the phone unlocked for this too.
step 'Building Release' xcodebuild -project "$ROOT/TelegramSticker.xcodeproj" -scheme TelegramSticker \
  -configuration Release -destination "platform=iOS,id=$DEVICE" -destination-timeout 30 \
  -derivedDataPath "$ROOT/.build/Device" -allowProvisioningUpdates build
step 'Installing' xcrun devicectl device install app --device "$DEVICE" \
  "$ROOT/.build/Device/Build/Products/Release-iphoneos/TelegramSticker.app"
step 'Opening' xcrun devicectl device process launch --terminate-existing --device "$DEVICE" "$BUNDLE_ID"
echo 'Installed and opened StickerBridge.'
