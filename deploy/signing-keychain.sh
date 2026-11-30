#!/bin/bash
# Makes the keychain that signs the engine programs, once per Mac.
#
#   deploy/signing-keychain.sh               on this Mac
#   deploy/signing-keychain.sh <ssh host>    copies this Mac's keychain to a host
#
# macOS keeps a privacy grant (Full Disk Access, Documents, Desktop) for the
# signature of a program. An ad-hoc signature changes with every build, so
# every deploy asked again, and git waited on a prompt nobody saw. Signed
# with this one certificate and a fixed identifier, every build is the same
# program to macOS: a grant is given once and stays.
#
# machine.sh, deploy-host.sh --local and the app build sign with it when
# ~/Library/Keychains/bastion-signing.keychain-db exists, ad-hoc otherwise.
set -euo pipefail

name="Bastion Engine Signing"
kc="$HOME/Library/Keychains/bastion-signing.keychain-db"

# codesign finds an identity that is not trusted only in a keychain of the
# search list. The list keeps its order, with this keychain added at its end.
add_to_search_list='
kc="$HOME/Library/Keychains/bastion-signing.keychain-db"
list=$(security list-keychains -d user | tr -d "\"")
case "$list" in *bastion-signing*) ;; *) security list-keychains -d user -s $list "$kc" ;; esac'

if [ $# -eq 1 ]; then
    [ -f "$kc" ] || { echo "signing-keychain.sh: no keychain here yet. Run it with no host first" >&2; exit 1; }
    scp -q "$kc" "$1:Library/Keychains/bastion-signing.keychain-db"
    # bash, not the login shell: zsh does not split $list into paths.
    ssh "$1" bash -s <<< "$add_to_search_list"
    echo "the keychain is on $1"
    exit 0
fi

if [ -f "$kc" ]; then
    echo "signing-keychain.sh: $kc exists already"
    exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/cert.cnf" << EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
# LibreSSL of macOS: its .p12 is one that `security import` reads.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$work/cert.cnf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2> /dev/null
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$name" \
    -out "$work/id.p12" -passout pass:import
# ponytail: an empty password, so that a deploy over ssh unlocks it with no
# prompt. Whoever runs code as this user could replace the engine program
# anyway; the key adds nothing to that.
security create-keychain -p "" "$kc"
security set-keychain-settings "$kc"
security unlock-keychain -p "" "$kc"
security import "$work/id.p12" -k "$kc" -P import -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$kc" > /dev/null
bash -c "$add_to_search_list"
echo "made $kc"
