#!/bin/zsh
set -euo pipefail
keys="$HOME/Library/Application Support/Eevee Release"
umask 077
mkdir -p "$keys"
if [[ ! -f $keys/android.p12 ]]; then
  [[ -n ${JAVA_HOME:-} ]] || export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
  if [[ -x $JAVA_HOME/bin/keytool ]]; then
    openssl rand -hex 24 > "$keys/android-password"
    "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$keys/android.p12" -storetype PKCS12 -storepass:file "$keys/android-password" -alias eevee -keyalg RSA -keysize 4096 -validity 18250 -dname "CN=Eevee Release" 2>/dev/null
    echo "Made one for the Android app, in $keys"
  else echo "No key for the Android app was made: that needs Android Studio, or JAVA_HOME."; fi
fi
if [[ -f $keys/release.keychain-db ]]; then echo "There is one for the Mac app already, in $keys"; exit 0; fi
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
