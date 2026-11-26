#!/usr/bin/env bash
# One-time: create a self-signed code-signing identity in the login keychain.
# A stable identity keeps macOS permissions (Microphone, Speech, Accessibility)
# granted across rebuilds. Not needed if you have an Apple Developer certificate.
set -euo pipefail
NAME="${1:-Cachalot Dev}"
if security find-certificate -c "$NAME" >/dev/null 2>&1; then
  echo "Identity '$NAME' already exists."; exit 0
fi
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cfg" <<CFG
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CFG
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cfg" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/id.p12" -passout pass:orcaspeak
security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
  -P orcaspeak -T /usr/bin/codesign >/dev/null
echo "Created code-signing identity '$NAME'."
