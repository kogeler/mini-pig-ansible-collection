#!/usr/bin/env python3
"""Build a flat APT repo of dummy kernels, named and versioned like real ones.

Usage: make_repo.py REPO_DIR ORIGIN:RELEASE...   (ORIGIN: stock, bpo or acme)
Every stock kernel also gets a matching linux-image-amd64 metapackage.
"""
import hashlib
import pathlib
import subprocess
import sys
import tempfile

BOOT_BYTES = 4 * 1024 * 1024


def build(repo, name, version, depends=(), boot_file=None):
    control = (
        f"Package: {name}\nVersion: {version}\nArchitecture: amd64\n"
        "Maintainer: Molecule <root@localhost>\nSection: kernel\n"
        + (f"Depends: {', '.join(depends)}\n" if depends else "")
        + "Description: dummy kernel package\n"
    )
    deb = repo / f"{name}_{version}_amd64.deb"
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)
        root.chmod(0o755)
        (root / "DEBIAN").mkdir()
        (root / "DEBIAN/control").write_text(control)
        if boot_file:
            (root / "boot").mkdir()
            (root / "boot" / boot_file).write_bytes(bytes(BOOT_BYTES))
        subprocess.run(
            ["dpkg-deb", "--root-owner-group", "-Zgzip", "--build", tmp, str(deb)],
            check=True, stdout=subprocess.DEVNULL,
        )
    data = deb.read_bytes()
    return (
        f"{control}Filename: ./{deb.name}\nSize: {len(data)}\n"
        f"SHA256: {hashlib.sha256(data).hexdigest()}\n"
    )


def kernel(repo, origin, release):
    abi = release.partition("-")[0]
    upstream, _, local = abi.partition("+")
    if origin == "acme":
        prefix, version = "acme-", f"{upstream}-1+acme1.1"
    else:
        revision = int((local.split(".") + ["0"])[1]) + 1
        prefix = ""
        version = f"{upstream}-{revision}" + ("~bpo13+1" if origin == "bpo" else "")
    same = f"(= {version})"
    full = f"{release}-amd64"
    image, base, modules, binary, headers = (
        f"{prefix}linux-{part}-{full}"
        for part in ("image", "base", "modules", "binary", "headers")
    )
    common, kbuild = f"{prefix}linux-headers-{abi}-common", f"{prefix}linux-kbuild-{abi}"
    yield build(repo, base, version)
    if int(upstream.split(".")[0]) < 92:
        yield build(repo, image, version, [f"{base} {same}"], f"vmlinuz-{full}")
    else:
        yield build(repo, modules, version, [f"{base} {same}"])
        yield build(repo, binary, version, [f"{base} {same}"], f"vmlinuz-{full}")
        yield build(repo, image, version, [f"{p} {same}" for p in (base, binary, modules)])
    yield build(repo, kbuild, version)
    yield build(repo, common, version)
    yield build(repo, headers, version, [f"{common} {same}", kbuild])
    if origin == "stock":
        yield build(repo, "linux-image-amd64", version, [f"{image} {same}"])


def main():
    repo = pathlib.Path(sys.argv[1])
    repo.mkdir(parents=True, exist_ok=True)
    stanzas = [s for spec in sys.argv[2:] for s in kernel(repo, *spec.split(":", 1))]
    (repo / "Packages").write_text("\n".join(stanzas))


if __name__ == "__main__":
    main()
