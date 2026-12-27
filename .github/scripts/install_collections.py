#!/usr/bin/env python3
"""Install the dependencies of galaxy.yml.

Galaxy answers 503 now and then, sometimes for hours. Then the newest releases
come from the repositories the collections are built from.
"""
import pathlib
import re
import subprocess
import sys
import tempfile
import time

import yaml

INSTALL = ["ansible-galaxy", "collection", "install", "--force"]
# Not https://github.com/ansible-collections/<name>.git
REPOSITORIES = {
    "containers.podman": "https://github.com/containers/ansible-podman-collections.git",
    "community.library_inventory_filtering_v1": "https://github.com/ansible-collections/community.library_inventory_filtering.git",
}


def run(cmd, attempts=3):
    for attempt in range(1, attempts + 1):
        if subprocess.run(cmd, check=False).returncode == 0:
            return True
        if attempt < attempts:
            time.sleep(10 * attempt)
    return False


def dependencies(galaxy_yml):
    return yaml.safe_load(galaxy_yml.read_text()).get("dependencies") or {}


def newest_release(url):
    refs = subprocess.run(["git", "ls-remote", "--tags", "--refs", url], check=True, capture_output=True, text=True).stdout
    tags = [line.rsplit("/", 1)[1] for line in refs.splitlines()]
    releases = [t for t in tags if re.fullmatch(r"v?\d+\.\d+\.\d+", t)]
    return max(releases, key=lambda t: [int(n) for n in t.lstrip("v").split(".")])


def install_from_git(names, workdir):
    seen = set()
    while names:
        name = names.pop()
        if name in seen:
            continue
        seen.add(name)
        url = REPOSITORIES.get(name, f"https://github.com/ansible-collections/{name}.git")
        tag = newest_release(url)
        source = workdir / name
        print(f"== {name} {tag} from {url}", flush=True)
        if not run(["git", "clone", "--quiet", "--depth", "1", "--branch", tag, url, str(source)]):
            return False
        if not run([*INSTALL, "--no-deps", str(source)], attempts=1):
            return False
        names.extend(dependencies(source / "galaxy.yml"))
    return True


wanted = dependencies(pathlib.Path("galaxy.yml"))
if run([*INSTALL, *(f"{name}:{version}" for name, version in wanted.items())]):
    sys.exit(0)
print("== Galaxy does not answer, using the source repositories", flush=True)
with tempfile.TemporaryDirectory() as tmp:
    sys.exit(0 if install_from_git(list(wanted), pathlib.Path(tmp)) else 1)
