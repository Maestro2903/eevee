#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
root=$PWD app=/Applications/Eevee.app

[[ ${1:-} == --skip-build ]] || ./scripts/build.sh
codesign --verify --strict build/Eevee.app

running=($(pgrep -f "^($app|$root/(build|dist)/Eevee.app)/Contents/MacOS/Eevee\$" || true))
if (( $#running )); then
  echo "$(date -u +%FT%TZ) | install | Eevee is closing for a new version" >> ~/Library/Logs/Eevee.log
  kill $running
  for _ in {1..50}; do kill -0 $running 2>/dev/null || break; sleep 0.1; done
fi

rm -rf "$app"
ditto build/Eevee.app "$app"
rm -rf build/Eevee.app dist/Eevee.app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
open "$app"
echo "Installed $app $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
