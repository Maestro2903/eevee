#!/bin/zsh
set -euo pipefail
me=${0:A}
usage="Usage: scripts/cloud.sh               put it there, or update it
       scripts/cloud.sh --agents      also let agents work there while this Mac sleeps. Asks for a Claude key
       scripts/cloud.sh --no-agents   stop that, and take the key away again
       scripts/cloud.sh --new-key     change the relay's keys. Every phone has to be paired again"
cd "${me:h}/../cloud"
export WRANGLER_SEND_METRICS=false
kept="$HOME/Library/Application Support/Eevee/cloud.json"
want=${1:-}
[[ $want == (|--agents|--no-agents|--new-key) ]] || { print -r -- "$usage" >&2; exit 1 }

npm ci --silent --no-fund --no-audit
wrangler() { ./node_modules/.bin/wrangler "$@" }
wrangler whoami 2>/dev/null | grep -q "You are logged in" || { echo "Sign in to Cloudflare in the browser that opens."; wrangler login }
secret() { print -rn -- "$2" | wrangler secret put "$1" >/dev/null 2>&1 || { echo "$1 couldn't be saved on Cloudflare." >&2; exit 1 } }
gone() {
    print y | wrangler secret delete "$1" >/dev/null 2>&1 || true
    local left; left=$(wrangler secret list 2>/dev/null) || { echo "Cloudflare didn't say whether the AI's key is gone. Run this again." >&2; exit 1 }
    [[ $left != *\"$1\"* ]] || { echo "The AI's key is still on Cloudflare. Delete $1 in its dashboard: Workers, eevee-link, Settings." >&2; exit 1 }
}
had() { [[ -f $kept ]] && plutil -extract "$1" raw -o - "$kept" 2>/dev/null || true }

claude=""
if [[ $want == --agents ]]; then
    echo "Agents need a Claude key on your Cloudflare account. They read web pages and what you type to them, and never this Mac's files."
    echo "Make a key only for this at https://platform.claude.com/settings/keys, and set a monthly limit there."
    read -rs "claude?Paste the key (it won't show): "; echo
    claude=${claude//[[:space:]]/}
    [[ $claude == sk-ant-* ]] || { echo "That isn't a Claude key. They start with sk-ant-." >&2; exit 1 }
    code=$(print -r -- "header = \"x-api-key: $claude\"" | curl -s -o /dev/null -m 15 -w '%{http_code}' -H "anthropic-version: 2023-06-01" -K - https://api.anthropic.com/v1/models || true)
    [[ $code == 200 ]] || { echo "Claude didn't take that key ($code)." >&2; exit 1 }
fi

key="" mac="" agents=$(had agents) mind=$(had mind)
if [[ $want != --new-key ]]; then key=$(had key); mac=$(had mac); fi
[[ ${#key} -ge 32 ]] || key=$(openssl rand -hex 32)
[[ ${#mac} -ge 32 && $mac != $key ]] || mac=$(openssl rand -hex 32)

out=$(wrangler deploy 2>&1) || { echo "$out" >&2; exit 1 }
url=$(print -r -- "$out" | grep -oE 'https://[a-z0-9.-]+\.workers\.dev' | head -1)
[[ -n $url ]] || { echo "$out" >&2; echo "Cloudflare gave no address. Turn on workers.dev in its dashboard, then run this again." >&2; exit 1 }
secret LINK_KEY "$key"
secret MAC_KEY "$mac"
if [[ $want == --agents ]]; then
    secret ANTHROPIC_API_KEY "$claude"
    gone AGENT
    agents=true mind=claude
elif [[ $want == --no-agents ]]; then
    gone ANTHROPIC_API_KEY
    gone AGENT
    mind=""
    agents=false
fi
[[ $agents == true ]] || agents=false

mkdir -p "${kept:h}"
(umask 077; print -r -- "{\"url\":\"$url\",\"key\":\"$key\",\"mac\":\"$mac\",\"agents\":$agents${mind:+,\"mind\":\"$mind\"}}" > "$kept")
chmod 600 "$kept"

for _ in {1..40}; do
    code=$(print -r -- "header = \"Authorization: Bearer $mac\"" | curl -s -o /dev/null -m 10 -w '%{http_code}' -K - "$url/link?role=mac" || true)
    [[ $code == 426 ]] && break
    sleep 1
done
[[ $code == 426 ]] || { echo "The relay is up, but doesn't take the key yet ($code). Wait a minute, then run this again." >&2; exit 1 }
echo "The relay is ready. Reopen Eevee, then choose Settings > iPhone."
[[ $agents == false ]] || echo "Cloud agents are on. Ask Eevee to do something \"in the cloud\", or type to it on your iPhone while this Mac sleeps."
