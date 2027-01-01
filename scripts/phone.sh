#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../phone"
found=$(mktemp); trap 'rm -f "$found"' EXIT

xcrun devicectl list devices --json-output "$found" >/dev/null 2>&1 || true
phone=$(/usr/bin/python3 - "$found" <<'P'
import json, sys
try: devices = json.load(open(sys.argv[1]))["result"]["devices"]
except (OSError, ValueError, KeyError): devices = []
for d in devices:
    hardware, link = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if d.get("visibilityClass") == "simulators": continue
    if hardware.get("platform") == "iOS" and hardware.get("reality", "physical") == "physical" and link.get("tunnelState") in ("connected", "disconnected"):
        print(hardware["udid"]); break
P
)
[[ -n $phone ]] || { echo "No iPhone found. Plug it in, unlock it and choose Trust, then run this again." >&2; exit 1 }

if [[ $(xcrun devicectl device info details --device "$phone" --timeout 25 2>&1) == *"Developer Mode is turned off"* ]]; then
    echo "Turn on Developer Mode on the iPhone: Settings > Privacy & Security > Developer Mode, at the bottom. It restarts. Unlock it, choose Turn On, then run this again." >&2; exit 1
fi

team=$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject -nameopt multiline 2>/dev/null | awk -F' = ' '/organizationalUnitName/ {print $2; exit}')
[[ -n $team ]] || { echo "Xcode has no signing certificate yet. Add your Apple account in Xcode > Settings > Accounts, then run this again." >&2; exit 1 }

echo "Building"
out="$PWD/.build"
xcodebuild build -skipPackagePluginValidation -project Eevee.xcodeproj -scheme Eevee -configuration Release -destination "id=$phone" -derivedDataPath "$out" \
    -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" EEVEE_ID="com.eevee.phone.${team:l}" -quiet || {
    echo "It didn't build. The reason is above." >&2; exit 1 }
echo "Installing"
xcrun devicectl device install app --device "$phone" "$out/Build/Products/Release-iphoneos/Eevee.app" >/dev/null
echo "Eevee is on your iPhone. If it won't open, go to Settings > General > VPN & Device Management and trust your account."
echo "Then on this Mac: Eevee > Settings > Phone > Add phone."
