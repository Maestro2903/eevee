#!/bin/zsh
set -euo pipefail
me=${0:A}
usage="Usage: scripts/setup.sh              asks whether you want the iPhone app too
       scripts/setup.sh --mac        only this Mac
       scripts/setup.sh --iphone     both
       scripts/setup.sh --check      only says what's missing. Add --iphone to check for that too"
cd "${me:h}/.."
iphone="" check=""
for a in "$@"; do
    case $a in
        --mac) iphone=no;; --iphone) iphone=yes;; --check) check=yes;;
        *) print -r -- "$usage" >&2; exit 1;;
    esac
done
[[ -z $check ]] || iphone=${iphone:-no}
yes() { local a; read -r "a?$1 [y/n] " || return 1; [[ $a == [yY]* ]] }

echo "Eevee runs on your own Mac, with your own keys. You'll need one from Deepgram and one from Anthropic. It asks for them when it opens."
if [[ -z $iphone ]]; then
    if yes "Do you want to put it on your iPhone too?"; then iphone=yes; else iphone=no; fi
fi

export PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin"
missing=()
[[ $(uname -m) == arm64 ]] || missing+=("A Mac with Apple silicon. This one has an Intel processor, which Eevee can't use.")
macos=$(sw_vers -productVersion)
(( ${macos%%.*} >= 26 )) || missing+=("macOS 26 or later. This Mac has $macos. Update it in System Settings > General > Software Update.")
xcode=$(xcodebuild -version 2>/dev/null | awk 'NR == 1 {print $2}' || true)
if [[ -z $xcode ]]; then
    if [[ -d /Applications/Xcode.app ]]; then missing+=("Xcode is here, but isn't the one in use. Run: sudo xcode-select -s /Applications/Xcode.app")
    else missing+=("Xcode 26 or later. Get it free in the App Store, then open it once."); fi
elif (( ${xcode%%.*} < 26 )); then missing+=("Xcode 26 or later. You have $xcode. Update it in the App Store.")
elif ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then missing+=("Xcode isn't finished installing. Open it once, agree to its terms and let it finish."); fi
if ! command -v uv >/dev/null; then
    if [[ -z $check ]] && yes "Eevee needs uv, which fetches Python for it. Install it now from astral.sh?"; then curl -LsSf https://astral.sh/uv/install.sh | sh; fi
    command -v uv >/dev/null || missing+=("uv, which fetches Python. See https://docs.astral.sh/uv/")
fi
if [[ $iphone == yes ]]; then
    security find-certificate -c "Apple Development" >/dev/null 2>&1 ||
        missing+=("Your Apple account in Xcode, so it can sign the iPhone app. Add it in Xcode > Settings > Accounts, then choose Manage Certificates > + > Apple Development. A free account works.")
fi
if (( $#missing )); then
    echo; echo "Before Eevee can be set up, this Mac needs:"
    for m in "$missing[@]"; do echo "  - $m"; done
    echo; echo "Then run this again."
    exit 1
fi
echo "This Mac has everything it needs."
[[ -z $check ]] || exit 0

echo; echo "Building Eevee. The first time takes a few minutes"
./scripts/install.sh
if [[ $iphone == yes ]]; then
    echo; yes "Plug in your iPhone, unlock it and choose Trust. Ready?" || { echo "When you are, run ./scripts/phone.sh"; exit 0 }
    until ./scripts/phone.sh; do echo; yes "Try the iPhone again?" || { echo "When you're ready, run ./scripts/phone.sh"; exit 1 }; done
fi
echo; echo "Done. Eevee is open and asks for your keys, with a button to get each one."
[[ $iphone == no ]] || echo "Add the Cloudflare token there too, then scan the code with Eevee on your iPhone."
