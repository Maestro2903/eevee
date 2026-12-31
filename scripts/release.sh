#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
root=$PWD
version=$(plutil -extract CFBundleShortVersionString raw app/Resources/Info.plist)

[[ ${1:-} == --skip-build ]] || ./scripts/build.sh
rm -rf dist && mkdir dist
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app=$work/Eevee.app
ditto build/Eevee.app "$app"
codesign --remove-signature "$app"
rm -rf "$app/Contents/_CodeSignature"
plutil -remove EeveeBrain "$app/Contents/Info.plist"
strip -Sx "$app/Contents/MacOS/Eevee" 2>/dev/null

brain=$app/Contents/Resources/brain
mkdir -p "$brain"
python=$(cd brain && uv python find --managed-python --no-project 3.13)
ditto "${${python:A}:h:h}" "$brain/python"
rm -rf "$brain/python/"{include,share} "$brain/python/lib/python3.13/"{test,idlelib,tkinter,ensurepip,EXTERNALLY-MANAGED} "$brain/python/lib/"{tcl*,tk*,itcl*,thread*,pkgconfig}(N)
(cd brain && uv export --quiet --frozen --no-dev --no-emit-project --format requirements-txt) > dist/requirements.txt
uv pip install --quiet --python "$brain/python/bin/python3" --link-mode copy --no-deps --require-hashes -r dist/requirements.txt
rm dist/requirements.txt
rsync -a --exclude __pycache__ brain/eevee_brain "$brain/"
find "$brain" -name __pycache__ -prune -exec rm -rf {} +
find "$brain/python/bin" -type f ! -name 'python3*' -delete
find "$brain" -type l ! -exec test -e {} \; -delete
old=${${python:A}:h:h}
grep -rlI --null "$old" "$brain" | xargs -0 sed -i '' "s#$old#/install#g"
install_name_tool -id @rpath/libpython3.13.dylib "$brain/python/lib/libpython3.13.dylib" 2>/dev/null
codesign --force --sign - "$brain/python/lib/libpython3.13.dylib" 2>/dev/null
"$brain/python/bin/python3" -W ignore -m compileall -q -f -j 4 --invalidation-mode unchecked-hash -s "$brain" -p brain "$brain" 2>/dev/null || true
if grep -rqa "$HOME" "$app"; then echo "This build still mentions $HOME:"; grep -rla "$HOME" "$app" | head; exit 1; fi

find "$brain" -type f \( -name '*.so' -o -name '*.dylib' -o -path '*/bin/python3*' \) -print0 | xargs -0 -n 40 codesign --force --sign - 2>/dev/null
keys="$HOME/Library/Application Support/Eevee Release"
if [[ -f $keys/release.keychain-db ]]; then
  security unlock-keychain -p "$(cat "$keys/password")" "$keys/release.keychain-db"
  codesign --force --options runtime --entitlements app/Resources/Eevee.entitlements --sign "Eevee Release" --keychain "$keys/release.keychain-db" "$app"
else
  echo "Not signed with a fixed name, so copies made from this can't update themselves. Run scripts/release-key.sh once."
  codesign --force --options runtime --entitlements app/Resources/Eevee.entitlements --sign - "$app"
fi
codesign --verify --deep --strict "$app"
mine=$(security find-identity -v -p codesigning 2>/dev/null | sed -nE 's/.*"(Apple [^"]*)".*/\1/p' | sort -u)
if [[ -n $mine ]] && grep -rqaF -e "$mine" "$app"; then echo "This build still says who signed it before, so it wasn't kept." >&2; exit 1; fi

zip=Eevee-$version-arm64.zip
ditto -c -k --sequesterRsrc --keepParent "$app" "dist/$zip"
mv "$app" dist/
dmg=Eevee-$version-arm64.dmg ipa=Eevee-$version-iPhone-unsigned.ipa
./scripts/dmg.sh dist/Eevee.app "dist/$dmg"
./scripts/ipa.sh "dist/$ipa"
cd dist
for made in "$dmg" "$zip" "$ipa"; do
    shasum -a 256 "$made" > "$made.sha256"
    echo "Made dist/$made ($(du -h "$made" | cut -f1 | tr -d ' '))"
done
