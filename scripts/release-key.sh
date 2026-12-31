#!/bin/zsh
set -euo pipefail
keys="$HOME/Library/Application Support/Eevee Release"
if [[ -f $keys/release.keychain-db ]]; then echo "There is one already, in $keys"; exit 0; fi
umask 077
mkdir -p "$keys"
cd "$keys"
print -r -- '[req]
distinguished_name=d
x509_extensions=x
prompt=no
[d]
CN=Eevee Release
[x]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning' > request.cnf
openssl rand -hex 24 > password
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -keyout release.key.pem -out release.cert.pem -days 7300 -config request.cnf 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey release.key.pem -in release.cert.pem -out release.p12 -passout file:password
security create-keychain -p "$(cat password)" "$keys/release.keychain-db"
security set-keychain-settings "$keys/release.keychain-db"
security unlock-keychain -p "$(cat password)" "$keys/release.keychain-db"
security import release.p12 -k "$keys/release.keychain-db" -P "$(cat password)" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$(cat password)" "$keys/release.keychain-db" >/dev/null 2>&1
echo "Made. Keep a copy of this folder somewhere safe and never share it: $keys"
echo "Without it, copies that people have can't take your next update."
