#!/bin/zsh
set -euo pipefail
ask=${1:-"what's the weather in Tokyo?"}
cd "${0:A:h}/.."
tmp=$(mktemp -d)
say -v Samantha -o "$tmp/q.wav" --data-format=LEI16@16000 "[[slnc 5000]] Eevee, $ask"
export EEVEE_DEMO_DIR="$tmp"
brain/.venv/bin/python brain/tests/standins.py "Eevee, $ask" & fake=$!
trap 'kill $fake 2>/dev/null; rm -rf "$tmp"' EXIT
sleep 2
EEVEE_DEMO=1 EEVEE_MIC_FILE="$tmp/q.wav" build/Eevee.app/Contents/MacOS/Eevee -ApplePersistenceIgnoreState YES
