#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
root=$PWD
command -v uv >/dev/null || { echo "Install uv first: https://docs.astral.sh/uv/"; exit 1; }

python=$(<brain/.python-version)
uv python find --managed-python --no-project "$python" >/dev/null 2>&1 || uv python install --quiet "$python" || { echo "This needs Python $python, which your uv doesn't know yet. Run: uv self update"; exit 1; }
(cd brain && uv sync --quiet --managed-python --python "$python")
(cd app && swift build -c release --quiet)
bin=$(cd app && swift build -c release --show-bin-path)

app=$root/build/Eevee.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Eevee" "$app/Contents/MacOS/Eevee"
cp app/Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace EeveeBrain -string "$root/brain" "$app/Contents/Info.plist"

cp -R app/Resources/Icons app/Resources/Logos app/Resources/Fonts app/Resources/orb.png "$app/Contents/Resources/"
cp cloud/relay.js app/Resources/Licences.txt "$app/Contents/Resources/"

art=$(mktemp -d)
mkdir "$art/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s app/Resources/icon.png --out "$art/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) app/Resources/icon.png --out "$art/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$art/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$art"

identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --options runtime --entitlements app/Resources/Eevee.entitlements --sign "${identity:--}" "$app"
echo "Built $app"
