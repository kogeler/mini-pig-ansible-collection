#!/bin/sh
# Rebuild ca/: the CAs of the scenario. Run by hand (needs openssl); the result is
# committed, the private keys are not kept.
set -eu

cd "$(dirname "$0")"
mkdir -p ca

for name in text src renewed; do
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc \
        -keyout /dev/null -out "ca/$name.crt" -days 36500 -subj "/CN=Molecule $name CA" \
        -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign
done
