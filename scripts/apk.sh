#!/bin/zsh
set -euo pipefail
out=${1:A}
cd "${0:A:h}/../android"
stop() { echo "$1" >&2; exit 1 }
[[ -n ${JAVA_HOME:-} ]] || export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
[[ -x $JAVA_HOME/bin/java ]] || stop "This needs Android Studio, or JAVA_HOME."
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
tools=$(print -l "$ANDROID_HOME"/build-tools/*(n) | tail -1)
[[ -x $tools/apksigner ]] || stop "Android's build tools aren't in $ANDROID_HOME."
keys="$HOME/Library/Application Support/Eevee Release"
[[ -f $keys/android.p12 ]] || stop "There's no key for the Android app yet. Run scripts/release-key.sh once."
./gradlew --quiet :app:assembleRelease
made=app/build/outputs/apk/release/app-release-unsigned.apk
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$tools/zipalign" -f -P 16 4 "$made" "$work/eevee.apk"
"$tools/apksigner" sign --ks "$keys/android.p12" --ks-key-alias eevee --ks-pass "file:$keys/android-password" --v4-signing-enabled false --out "$out" "$work/eevee.apk"
"$tools/apksigner" verify "$out"
if ! python3 -I -c 'import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
sys.exit(any(sys.argv[2].encode() in z.read(n) for n in z.namelist()))' "$out" "$HOME"; then rm "$out"; stop "This build mentions $HOME, so it wasn't kept."; fi
