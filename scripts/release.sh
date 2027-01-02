#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
root=$PWD
version=$(plutil -extract CFBundleShortVersionString raw app/Resources/Info.plist)

stop() { echo "$1" >&2; exit 1 }
built=$(grep -o 'MARKETING_VERSION = "[^"]*"' phone/Eevee.xcodeproj/project.pbxproj | sort -u)
[[ $built == "MARKETING_VERSION = \"$version\"" ]] || stop "The Mac's version is $version, and the iPhone's: $built"
grep -q "^## $version" CHANGELOG.md || stop "CHANGELOG.md says nothing about $version yet."
there=$(shasum cloud/relay.js)
(cd cloud && npm run bundle) > /tmp/eevee-bundle.$$ 2>&1 || { cat /tmp/eevee-bundle.$$; rm /tmp/eevee-bundle.$$; stop "The relay couldn't be bundled. Run npm ci in cloud first."; }
rm /tmp/eevee-bundle.$$
[[ $(shasum cloud/relay.js) == "$there" ]] || stop "cloud/relay.js wasn't up to date. It is now, so run this again."
if [[ -n $(git status --porcelain) ]]; then echo "Not everything is committed, so this build is only for trying."; fi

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
wanted=$(<brain/.python-version)
python=$(uv python find --managed-python --no-project "$wanted") || stop "Python $wanted isn't here. Run scripts/build.sh first."
[[ $("$python" -c 'import platform; print(platform.python_version())') == "$wanted" ]] || stop "This isn't Python $wanted: $python"
ditto "${${python:A}:h:h}" "$brain/python"
rm -rf "$brain/python/"{include,share} "$brain/python/lib/python3.13/"{test,idlelib,tkinter,ensurepip,EXTERNALLY-MANAGED} "$brain/python/lib/"{tcl*,tk*,itcl*,thread*,pkgconfig}(N)
(cd brain && uv export --quiet --frozen --no-dev --no-emit-project --format requirements-txt) > dist/requirements.txt
uv pip install --quiet --python "$brain/python/bin/python3" --link-mode copy --no-deps --require-hashes -r dist/requirements.txt
rm dist/requirements.txt
rsync -a --exclude __pycache__ brain/eevee_brain "$brain/"
rm -rf "$brain/python/lib/python3.13/site-packages/"pip(N) "$brain/python/lib/python3.13/site-packages/"pip-*.dist-info(N)
find "$brain" -name __pycache__ -prune -exec rm -rf {} +
find "$brain/python/bin" -type f ! -name 'python3*' -delete
find "$brain" -type l ! -exec test -e {} \; -delete
old=${${python:A}:h:h}
grep -rlI --null "$old" "$brain" | xargs -0 sed -i '' "s#$old#/install#g"
install_name_tool -id @rpath/libpython3.13.dylib "$brain/python/lib/libpython3.13.dylib" 2>/dev/null
codesign --force --sign - "$brain/python/lib/libpython3.13.dylib" 2>/dev/null
"$brain/python/bin/python3" -W ignore -m compileall -q -f -j 4 --invalidation-mode unchecked-hash -s "$brain" -p brain "$brain" > "$work/compile.log" 2>&1 || echo "Some files weren't compiled, which is usual for templates: $(grep -c . "$work/compile.log") lines."
keys='sk-ant-[A-Za-z0-9_-]{30,}|sk-(proj|or|svcacct)-[A-Za-z0-9_-]{24,}|gh[pousr]_[A-Za-z0-9]{36}|[0-9]{6,}-[a-z0-9]{32}\.apps\.googleusercontent\.com|bb_(live|test)_[A-Za-z0-9_-]{16,}'
if LC_ALL=C grep -rqaE "$keys" "$app"; then echo "Somebody's key is in this build:"; LC_ALL=C grep -rlaE "$keys" "$app" | head; exit 1; fi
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
(cd "$brain" && PYTHONDONTWRITEBYTECODE=1 PYTHONNOUSERSITE=1 ./python/bin/python3 -W ignore -c 'import importlib, pkgutil, eevee_brain
for m in pkgutil.iter_modules(eevee_brain.__path__):
    if m.name != "__main__": importlib.import_module(f"eevee_brain.{m.name}")') 2> "$work/brain.log" || { tail -5 "$work/brain.log" >&2; stop "The packaged brain doesn't load."; }
mine=$(security find-identity -v -p codesigning 2>/dev/null | sed -nE 's/.*"(Apple [^"]*)".*/\1/p' | sort -u)
if [[ -n $mine ]] && grep -rqaF -e "$mine" "$app"; then echo "This build still says who signed it before, so it wasn't kept." >&2; exit 1; fi

zip=Eevee-$version-arm64.zip
ditto -c -k --sequesterRsrc --keepParent "$app" "dist/$zip"
mv "$app" dist/
dmg=Eevee-$version-arm64.dmg ipa=Eevee-$version-iPhone-unsigned.ipa apk=Eevee-$version-Android.apk
./scripts/dmg.sh dist/Eevee.app "dist/$dmg"
./scripts/ipa.sh "dist/$ipa"
./scripts/apk.sh "dist/$apk"
cd dist
for made in "$dmg" "$zip" "$ipa" "$apk"; do
    shasum -a 256 "$made" > "$made.sha256"
    echo "Made dist/$made ($(du -h "$made" | cut -f1 | tr -d ' '))"
done
