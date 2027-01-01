#!/bin/zsh
set -euo pipefail
out=${1:A}
cd "${0:A:h}/../phone"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
xcodebuild build -skipPackagePluginValidation -project Eevee.xcodeproj -scheme Eevee -configuration Release -destination generic/platform=iOS -derivedDataPath "$work/build" CODE_SIGNING_ALLOWED=NO -quiet
mkdir "$work/Payload"
app=$work/Payload/Eevee.app
ditto "$work/build/Build/Products/Release-iphoneos/Eevee.app" "$app"
strip -Sx "$app/Eevee" "$app"/PlugIns/Island.appex/Island "$app"/PlugIns/Share.appex/Share 2>/dev/null
for part in "$app"/PlugIns/*.appex "$app"; do
  rights=Shared.entitlements; [[ $part == "$app" ]] && rights=Eevee.entitlements
  sed -e 's/\$(EEVEE_ID)/com.eevee.phone/g' -e 's/\$(AppIdentifierPrefix)//g' "$rights" > "$work/rights.plist"
  codesign --force --sign - --entitlements "$work/rights.plist" "$part" 2>/dev/null
done
if grep -rqaF -e "$HOME" -e "$work" "$app" || [[ -n $(find "$app" -name '*.mobileprovision') ]] || codesign -dvv "$app" "$app"/PlugIns/*.appex 2>&1 | grep -q '^Authority='; then echo "This build says who made it, so it wasn't kept." >&2; exit 1; fi
rm -f "$out"
(cd "$work" && ditto -c -k --norsrc --keepParent Payload "$out")
