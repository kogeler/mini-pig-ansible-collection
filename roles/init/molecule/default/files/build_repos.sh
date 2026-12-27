#!/bin/sh
# Rebuild repos/: small signed APT repositories, each with its own key and
# package. Run by hand (needs gpg and dpkg-dev) when the set changes; the result
# is committed, the private keys are not kept.
set -eu

cd "$(dirname "$0")"
rm -rf repos
mkdir -p repos/keys
repos=$PWD/repos

tmp=$(mktemp -d)
export GNUPGHOME="$tmp/gnupg"
mkdir -m 0700 "$GNUPGHOME"
trap 'gpgconf --kill all; rm -rf "$tmp"' EXIT

# key REPO: the signing key, public part exported as text and as binary
key() {
    gpg --batch --quiet --passphrase '' \
        --quick-generate-key "Molecule $1 <$1@example.invalid>" ed25519 sign never
    gpg --batch --armor --export "$1@example.invalid" > "$tmp/$1.asc"
    gpg --batch --export "$1@example.invalid" > "$tmp/$1.gpg"
}

# package NAME DIR
package() {
    mkdir -p "$tmp/$1/DEBIAN" "$2"
    cat > "$tmp/$1/DEBIAN/control" <<CONTROL
Package: $1
Version: 1.0
Architecture: all
Maintainer: Molecule <root@localhost>
Description: test package
CONTROL
    dpkg-deb --root-owner-group -Zgzip --build "$tmp/$1" "$2" >/dev/null
}

# source_package NAME DIR
source_package() {
    mkdir -p "$tmp/source/$1/debian" "$2"
    cat > "$tmp/source/$1/debian/control" <<CONTROL
Source: $1
Maintainer: Molecule <root@localhost>

Package: $1
Architecture: all
Description: test package
CONTROL
    cat > "$tmp/source/$1/debian/changelog" <<CHANGELOG
$1 (1.0) stable; urgency=low

  * Test package.

 -- Molecule <root@localhost>  Sat, 01 Jun 2024 00:00:00 +0000
CHANGELOG
    printf '#!/usr/bin/make -f\n' > "$tmp/source/$1/debian/rules"
    (cd "$2" && dpkg-source --format=1.0 --build "$tmp/source/$1" >/dev/null 2>&1)
}

# release REPO DIR [FIELD...]: sign an index of the files in DIR
release() {
    repo=$1
    cd "$2"
    shift 2
    {
        printf '%s\n' "Origin: molecule-$repo" "$@" \
            'Date: Sat, 01 Jun 2024 00:00:00 UTC' 'SHA256:'
        find . -type f \( -name Packages -o -name Sources \) | sed 's|^\./||' | sort \
            | while read -r file; do
                echo " $(sha256sum "$file" | cut -d' ' -f1) $(stat -c %s "$file") $file"
            done
    } | gpg --batch --local-user "$repo@example.invalid" --clearsign --output InRelease
    cd "$repos"
}

# classic REPO SUITE PACKAGE [source]
classic() {
    dist="$repos/$1/dists/$2"
    mkdir -p "$dist/main/binary-amd64"
    package "$3" "$repos/$1/pool/$2"
    cd "$repos/$1"
    dpkg-scanpackages "pool/$2" > "$dist/main/binary-amd64/Packages" 2>/dev/null
    if [ "${4:-}" = source ]; then
        source_package "$3" "$repos/$1/pool/$2"
        mkdir -p "$dist/main/source"
        dpkg-scansources "pool/$2" > "$dist/main/source/Sources" 2>/dev/null
    fi
    release "$1" "$dist" "Suite: $2" "Codename: $2" 'Architectures: amd64' 'Components: main'
}

# flat REPO PACKAGE
flat() {
    package "$2" "$repos/$1"
    cd "$repos/$1"
    dpkg-scanpackages . > Packages 2>/dev/null
    release "$1" "$repos/$1"
}

# The repositories are named after the way they get their key.
for repo in key-url key-url-binary key-url-misnamed key-text key-src key-path spare; do
    key "$repo"
done

classic key-url stable molecule-key-url
classic key-url-binary stable molecule-key-url-binary
classic key-url-binary testing molecule-key-url-binary-testing
classic key-url-misnamed stable molecule-key-url-misnamed
flat key-text molecule-key-text
classic key-src stable molecule-key-src source
classic key-path stable molecule-key-path
classic spare stable molecule-spare

cp "$tmp/key-url.asc" "$tmp/key-url-binary.gpg" "$tmp/key-text.asc" \
    "$tmp/key-src.asc" "$tmp/key-path.gpg" "$tmp/spare.asc" "$tmp/spare.gpg" keys/
# A text key under a name of a binary one, as Google serves its key.
cp "$tmp/key-url-misnamed.asc" keys/key-url-misnamed.gpg
