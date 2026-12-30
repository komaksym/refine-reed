#!/usr/bin/env bash
# Ensures a free, self-signed code-signing identity exists for local installs.
# macOS TCC keys Accessibility to the designated requirement; a stable certificate
# root keeps that requirement identical across builds, unlike ad-hoc signatures.
# Prints the keychain path on stdout. Never prints the keychain password.
set -euo pipefail

IDENTITY="${REED_LOCAL_SIGNING_IDENTITY:-Refine Reed Local Signing}"
KEYCHAIN="${REED_LOCAL_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/refine-reed-signing.keychain-db}"
PASSWORD_SERVICE="refine-reed-signing-keychain"

say() { printf 'local-signing: %s\n' "$*" >&2; }

keychain_password() {
    security find-generic-password -a "$USER" -s "$PASSWORD_SERVICE" -w 2>/dev/null
}

identity_present() {
    security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -Fq "\"$IDENTITY\""
}

search_list() {
    security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"$//'
}

add_to_search_list() {
    search_list | grep -Fxq "$KEYCHAIN" && return 0
    local entries=()
    while IFS= read -r entry; do
        [ -n "$entry" ] && entries+=("$entry")
    done < <(search_list)
    security list-keychains -d user -s "${entries[@]}" "$KEYCHAIN"
    search_list | grep -Fxq "$KEYCHAIN" || {
        say "FAIL: could not add $KEYCHAIN to the user keychain search list"
        exit 1
    }
}

if [ -f "$KEYCHAIN" ] && PASSWORD="$(keychain_password)"; then
    security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
    security set-keychain-settings "$KEYCHAIN"
    if identity_present; then
        add_to_search_list
        printf '%s\n' "$KEYCHAIN"
        exit 0
    fi
fi

say "creating self-signed identity \"$IDENTITY\" in $KEYCHAIN"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ ! -f "$KEYCHAIN" ] || ! PASSWORD="$(keychain_password)"; then
    rm -f "$KEYCHAIN"
    PASSWORD="$(/usr/bin/openssl rand -hex 24)"
    security add-generic-password -U -a "$USER" -s "$PASSWORD_SERVICE" \
        -l "Refine Reed signing keychain" -w "$PASSWORD" -T /usr/bin/security
    security create-keychain -p "$PASSWORD" "$KEYCHAIN"
fi
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"

cat >"$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CNF

/usr/bin/openssl req -new -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
P12_PASS="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$IDENTITY" -out "$WORK/identity.p12" -passout "pass:$P12_PASS"

security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$P12_PASS" -f pkcs12 \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYCHAIN" >/dev/null

add_to_search_list
identity_present || {
    say "FAIL: identity \"$IDENTITY\" is not usable for code signing in $KEYCHAIN"
    exit 1
}
say "identity ready"
printf '%s\n' "$KEYCHAIN"
