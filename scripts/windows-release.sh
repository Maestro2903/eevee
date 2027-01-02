#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
version=$(plutil -extract CFBundleShortVersionString raw app/Resources/Info.plist)
stop() { echo "$1" >&2; exit 1 }
key="$HOME/Library/Application Support/Eevee Release/windows-update.pem"
[[ -f $key ]] || stop "The key that signs updates for Windows isn't on this Mac."
openssl=/usr/bin/openssl
maker=$($openssl ec -in "$key" -pubout -outform DER 2>/dev/null | base64)
grep -qF "\"$maker\"" windows/Core/Updates.cs || stop "This isn't the key that Eevee for Windows trusts."
[[ -z $(git status --porcelain) ]] || stop "Not everything is committed, so GitHub didn't build this."
commit=$(git rev-parse HEAD)
run=$(gh run list --workflow windows.yml --commit "$commit" --status success --limit 1 --json databaseId --jq '.[0].databaseId // empty')
[[ -n $run ]] || stop "GitHub has no finished Windows build of this commit. Push it, and wait for the Windows check."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gh run download "$run" -n try -D "$work"
gh run download "$run" -n try-arm -D "$work"
mkdir -p dist
for kind in x64 ARM64; do
    name=Eevee-$version-Windows-$kind.exe
    [[ -f $work/$name ]] || stop "The Windows build has no $name."
    sum=$(shasum -a 256 "$work/$name" | cut -d ' ' -f 1)
    printf 'eevee windows update 1\n%s\n%s' "$version" "$sum" > "$work/says"
    $openssl dgst -sha256 -sign "$key" -out "$work/signed" "$work/says"
    $openssl ec -in "$key" -pubout -out "$work/maker.pem" 2>/dev/null
    $openssl dgst -sha256 -verify "$work/maker.pem" -signature "$work/signed" "$work/says" >/dev/null || stop "The signature of $name doesn't fit."
    base64 < "$work/signed" | tr -d '\n' > "dist/$name.sig"
    mv "$work/$name" "dist/$name"
    echo "$sum  $name" > "dist/$name.sha256"
    echo "Made dist/$name ($(du -h "dist/$name" | cut -f1 | tr -d ' ')), and signed it"
done
