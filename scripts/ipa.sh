#!/bin/zsh
set -euo pipefail
out=${1:A}
cd "${0:A:h}/../phone"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
xcodebuild build -project Eevee.xcodeproj -scheme Eevee -configuration Release -destination generic/platform=iOS -derivedDataPath "$work/build" CODE_SIGNING_ALLOWED=NO -quiet
mkdir "$work/Payload"
app=$work/Payload/Eevee.app
ditto "$work/build/Build/Products/Release-iphoneos/Eevee.app" "$app"
strip -Sx "$app/Eevee" "$app"/PlugIns/*.appex/Island 2>/dev/null
if grep -rqaF -e "$HOME" -e "$work" "$app" || [[ -n $(find "$app" -name '*.mobileprovision' -o -name _CodeSignature) ]]; then echo "This build says who made it, so it wasn't kept." >&2; exit 1; fi
rm -f "$out"
(cd "$work" && ditto -c -k --norsrc --keepParent Payload "$out")
