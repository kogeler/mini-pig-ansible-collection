# init

Brings a fresh Debian or Ubuntu host to a known baseline: APT, users, DNS, time,
kernel parameters, SSH. The role consists of areas, each with its own switch
`init_flow_control_<area>` (all on by default) and tag `init-<area>`. All
variables are in [`defaults/main.yml`](defaults/main.yml), the areas are
described in [`AGENTS.md`](AGENTS.md). This file covers what needs more than a
line: APT repositories, CAs, the reboot and the sudo rights of the Ansible user.

## Requirements

- `ansible-core` 2.15 or newer
- `community.general` and `ansible.posix` collections
- `ansible_user` set in the inventory

## APT repositories

The base repositories need no settings. On Debian the role replaces
`/etc/apt/sources.list` with its own; the keys come from the
`debian-archive-keyring` package. On Ubuntu it leaves them alone.

Everything else goes into `init_apt_repositories_extra`, one entry per
repository. The role writes `/etc/apt/sources.list.d/<name>.sources`, puts the
key into `/etc/apt/keyrings` and refers to it in `Signed-By`, so a key is valid
for its own repository only.

```yaml
# A third-party kernel
init_apt_repositories_extra:
  - name: dkc
    uris: ["https://dkc-linux.romancello.net"]
    suites: ["trixie"]
    components: ["main"]
    architectures: ["amd64"]
    key_url: "https://dkc-linux.romancello.net/keys/dkc-archive-keyring.gpg"

init_packages_extra: ["dkc-linux-image-v3-amd64"]
init_apt_reboot_if_required: true
```

```yaml
init_apt_repositories_extra:
  # Google Cloud CLI: the package is `google-cloud-cli`
  - name: google-cloud
    uris: ["https://packages.cloud.google.com/apt"]
    suites: ["cloud-sdk"]
    components: ["main"]
    key_url: "https://packages.cloud.google.com/apt/doc/apt-key.gpg"

  # Ubuntu PPA (here ppa:git-core/ppa): the key comes from the key server by the
  # fingerprint shown on the page of the PPA
  - name: git-core
    uris: ["https://ppa.launchpadcontent.net/git-core/ppa/ubuntu"]
    suites: ["{{ ansible_facts['distribution_release'] }}"]
    components: ["main"]
    key_url: "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0xF911AB184317630C59970973E363C90F8F1B6217"

  # Flat repository: the suite is a path that ends with `/`, no components
  - name: example-flat
    uris: ["https://repo.example.com/debian"]
    suites: ["./"]
    key_src: "files/example-flat.asc"
```

### Fields

| Field | Required | Meaning |
|---|---|---|
| `name` | yes | Name of the files on the host: lower-case letters, digits, hyphens. Unique |
| `uris` | yes | Addresses |
| `suites` | yes | Suites, or paths that end with `/` for a flat repository |
| `components` | yes | Components. A flat repository has none |
| one of `key_*` | yes | The key, see below |
| `state` | | `present` (default) or `absent` |
| `types` | | `["deb"]` by default; add `deb-src` for sources |
| `architectures`, `languages`, `targets`, `enabled`, `pdiffs`, `by_hash`, `check_date`, `check_valid_until`, `date_max_future`, `inrelease_path` | | As in [`ansible.builtin.deb822_repository`](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/deb822_repository_module.html) |

Fields that turn the signature check off (`trusted`, `allow_insecure`,
`allow_weak`, `allow_downgrade_to_insecure`) are refused, and so is any other
unknown field. The names `debian`, `ubuntu`, `debian-archive-*` and
`ubuntu-keyring-*` belong to the systems.

### Keys

Exactly one per repository:

| Field | Source | File on the host |
|---|---|---|
| `key_url` | An address | `/etc/apt/keyrings/<name>.asc` or `.gpg`, by the content |
| `key_text` | The ASCII-armored key itself | `/etc/apt/keyrings/<name>.asc` |
| `key_src` | A `.asc` (text) or `.gpg` (binary) file on the controller | the same, with its extension |
| `key_path` | A file that is on the host already | stays where it is |

`key_url` is downloaded on every run: a new key arrives by itself, and the role
fails while the address does not answer. With `key_text` or `key_src` a run does
not depend on it.

### Check of a repository

When an entry or its key changes, the role updates the index of that repository
and fails with the message of APT if this does not work: a foreign key, a wrong
address, a missing suite. The repository is then taken off the host, so APT keeps
working and the next run checks it again. Repositories that did not change are
not checked: a third-party server that is down does not stop the role.

### Remove a repository

```yaml
init_apt_repositories_extra:
  - name: dkc
    state: absent
```

This removes `<name>.sources` and `<name>.list` with their keys. An entry that is
only deleted from the list stays on the host. Packages stay in both cases.

A name may be any file name here, so files the role did not create can be removed
the same way. That is also the answer to `Conflicting values set for option
Signed-By`: a repository added by hand under another name conflicts with the new
entry, remove the old one by its name.

The role removes the files of its own former xanmod and Google Cloud repositories
unless the list has an entry with the same name.

## CAs of the system

`init_ca_certificates` adds CAs to the ones every program of the host trusts, on
top of those of the distribution: a CA of your own for internal services, for
example. Tag `init-ca`.

```yaml
init_ca_certificates:
  - name: internal
    cert_src: "files/internal-ca.crt"
  - name: internal-old
    state: absent
```

| Field | Required | Meaning |
|---|---|---|
| `name` | yes | Name of the file on the host, `/usr/local/share/ca-certificates/<name>.crt`: lower-case letters, digits, hyphens. Unique |
| one of `cert_text`, `cert_src` | yes | The certificate itself, or a file on the controller. PEM, one certificate, no private key |
| `state` | | `present` (default) or `absent` |

An entry that is only deleted from the list stays on the host. Programs read the
store when they start: one that runs already has to be restarted. Containers and
browsers have a store of their own and do not see this one.

Whoever has the key of such a CA can pretend to be any site to this host, unless
the CA is limited to its own names (X.509 name constraints).

## Reboot

With `init_apt_reboot_if_required: true` the role reboots the host at the end if
`/var/run/reboot-required` exists or the running kernel is not the newest one in
`/boot`. Two builds of one version count as different kernels. A host whose boot
loader is set to another kernel than the newest reboots on every run: keep the
option off there.

## Sudo of the Ansible user

Members of the `sudo` group get passwordless sudo. The role also removes
`/etc/sudoers.d/90-cloud-init-users`, except when that file is what gives
`ansible_user` its rights. Add the user to the group and the file goes:

```yaml
init_users:
  - name: "deploy"
    groups: ["sudo"]
    password: "*"  # no password login
    ssh_keys: "ssh-ed25519 AAAA... deploy"
```

## Tests

Two scenarios on virtual machines, Debian 13 and Ubuntu 26.04
([`tests/vm/`](../../tests/vm/README.md)):

```bash
make -C roles/init/molecule default-vm-test
make -C roles/init/molecule kernel_cleanup-vm-test
```
