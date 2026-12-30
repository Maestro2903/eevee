#!/bin/zsh
set -euo pipefail
app=${1:A} out=${2:A}
cd "${0:A:h}/.."
settings=$(mktemp); trap 'rm -f "$settings"' EXIT
cat > "$settings" <<'P'
app = defines["app"]
files, symlinks = [app], {"Applications": "/Applications"}
background, icon = defines["art"], app + "/Contents/Resources/AppIcon.icns"
format, filesystem = "ULMO", "HFS+"
window_rect, default_view = ((240, 200), (660, 448)), "icon-view"
show_toolbar = show_sidebar = show_status_bar = show_pathbar = show_tab_view = False
icon_size, text_size, icon_locations = 112, 13, {"Eevee.app": (170, 153), "Applications": (490, 153)}
P
rm -f "$out"
uvx --quiet dmgbuild@2.0.0 -s "$settings" -D app="$app" -D art="$PWD/app/Resources/dmg.png" Eevee "$out" >/dev/null
hdiutil verify -quiet "$out"
