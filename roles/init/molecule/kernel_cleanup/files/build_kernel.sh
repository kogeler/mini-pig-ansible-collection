#!/bin/sh
# Build a dummy kernel split like Debian's: linux-image-* depends on
# linux-binary-*, which ships vmlinuz.
# Usage: build_kernel.sh REPO_DIR IMAGE VERSION [METAPACKAGE]
set -eu

repo=$1
image=$2
version=$3
metapackage=${4:-}

release=${image#*linux-image-}
binary=${image%%linux-image-*}linux-binary-$release
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# build NAME [DEPENDS]: package the tree in $tmp/NAME
build() {
    mkdir -p "$tmp/$1/DEBIAN"
    cat > "$tmp/$1/DEBIAN/control" <<CONTROL
Package: $1
Version: $version
Architecture: amd64
Maintainer: Molecule <root@localhost>
Description: dummy kernel package
${2:+Depends: $2 (= $version)}
CONTROL
    dpkg-deb --root-owner-group -Zgzip --build "$tmp/$1" "$repo"
}

mkdir -p "$repo" "$tmp/$binary/boot"
truncate -s 4M "$tmp/$binary/boot/vmlinuz-$release"
build "$binary"
build "$image" "$binary"
[ -z "$metapackage" ] || build "$metapackage" "$image"
