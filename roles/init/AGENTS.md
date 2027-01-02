# init - Agent Context

Context for AI agents working on `roles/init`, for **any** kind of task
(adding a sub-area, changing package/sysctl/DNS/SSH behaviour, debugging an
apply, refactoring, etc.). It describes what the role is, how it's laid out,
the per-area behaviour and its variables, the conventions to follow, and the
handful of non-obvious gotchas — including the handler/reboot ordering, which
is easy to break but is only one part of the role. For users the role has
`README.md`: the repository list, CAs, the reboot, sudo.

## What this role does

`roles/init` is the baseline host-bootstrap role for mini-pig deployments
(Debian, primarily bookworm/trixie, and Ubuntu). It takes a freshly-provisioned host to a
known baseline. The sub-areas are mostly independent:

- **grub** — preset grub-pc install device (BIOS hosts)
- **apt** — base sources, third-party repositories from one list, package
  install/remove, optional full upgrade, reboot-required detection
- **ca** — CAs of the system store, next to those of the distribution
- **dns** — DNS-over-TLS via systemd-resolved
- **users** — passwordless sudo, managed users + keys, root password/keys
- **time** — timezone + systemd-timesyncd NTP
- **kernel** — kernel cmdline (`GRUB_CMDLINE_LINUX_DEFAULT`) + sysfs tuning
- **sysctl** — persistent sysctl drop-in
- **hosts** — hostname + (optionally immutable) `/etc/hosts`
- **ssh** — sshd hardening, disable cloud key-fetch
- **mount** — optional btrfs data disk
- **s3** — optional awscli + `~/.aws` config
- **logs** — journald limits

## Layout & conventions

- `defaults/main.yml` — all user-facing `init_*` variables (every
  `init_flow_control_<area>` defaults `true`).
- `vars/main.yml` — internal constants: `_init_packages` (install set),
  `_init_packages_remove`, the repositories of the role itself
  (`_init_apt_repositories`) and what is derived from the merged list, config
  paths, `_init_sysctl_parameters`, `_init_grub_bios_boot_part_guid`.
- `tasks/main.yml` — dispatcher: one `include_tasks` per area, each gated by
  `when: init_flow_control_<area> | bool` and tagged `['init', 'init-<area>']`
  (so you can run a single area with `--tags init-<area>`).
- `tasks/<area>.yml` — the per-area work.
- `handlers/main.yml`, `templates/…`.

Conventions to keep when editing:

- Task names are prefixed `init | <area> | <description>`.
- User-facing vars are `init_*`; internal facts/registers are `_init_*`.
- Prefer native/collection modules over `shell`/`command` (collection-wide
  rule). The few surviving `command`/`shell` uses (`update-grub`,
  `btrfs filesystem resize`, `lsblk`, `linux-version`, `apt-get update` of one
  repository) are where no native module fits.
- Keep template/comment "why"s terse (one line); long rationale goes here.
- Tasks should stay idempotent; areas that intentionally use
  `changed_when: false` (e.g. `/etc/hosts` chattr toggles, `btrfs resize`,
  `update-grub`) do so to avoid false "changed" noise — preserve that intent.

## Apply order (`tasks/main.yml`)

| # | area | gate / notes |
|---|------|--------------|
| 0 | bare `user:` task | resolves `ansible_user`'s home into `_init_user_info` (consumed by `s3.yml`). |
| 1 | `grub.yml` | also tagged `init-apt` (it touches dpkg/debconf state). |
| 2 | `apt.yml` | includes `apt-cleanup.yml` right before the package install. |
| 3 | `apt-cleanup.yml` | second pass, after the upgrade; only when `init_apt_kernel_cleanup`; tagged `init-apt` + `init-apt-cleanup`. |
| 4 | `ca.yml` | after `apt.yml`: its package needs an APT index. |
| 5 | `dns.yml` | ends with `meta: flush_handlers`. |
| 6 | `users.yml` | |
| 7 | `time.yml` | ends with `meta: flush_handlers`. |
| 8 | `kernel.yml` | |
| 9 | `sysctl.yml` | |
| 10 | `hosts.yml` | |
| 11 | `ssh.yml` | |
| 12 | `mount.yml` | only when `init_block_dev != ''`. |
| 13 | `s3.yml` | only when both AWS keys are set. |
| 14 | `logs.yml` | |
| 15 | reboot decision task | notifies `reboot host` (see Handlers & reboot). |

The two `meta: flush_handlers` (dns step 5, time step 7) start
systemd-resolved / systemd-timesyncd within the run. They also constrain when
the reboot may be notified — see below.

## Sub-areas

- **grub.yml** — *grub-pc install device only* (which disk the bootloader
  installs to). Gathers `package_facts`, detects BIOS vs UEFI via
  `/sys/firmware/efi`; on BIOS hosts with `grub-pc`, enumerates disks from
  `lsblk` and selects MBR (`dos`) disks or GPT disks carrying a `bios_grub`
  partition (`_init_grub_bios_boot_part_guid`), then presets
  `grub-pc/install_devices` via `debconf`. Manual override:
  `init_grub_install_devices`. UEFI hosts and hosts without `grub-pc` are
  skipped. **Unrelated to the kernel cmdline** (that's `kernel.yml`).
- **apt.yml** — in this order, which matters:
  1. `apt-validate.yml`: refuses a wrong `init_apt_repositories_extra` before
     anything changes.
  2. Disables unattended-upgrade in `20auto-upgrades`.
  3. Removes repository files: absent entries, and older formats of present ones.
     Before any apt call, because two entries of one repository with different
     keys stop APT altogether (`Conflicting values set for option Signed-By`).
  4. Debian only: replaces `sources.list`, removes `debian.sources` and
     `non-free-firmware.list`. The base repositories are not entries of the list:
     then they would have to be cut out of the stock file. Their key belongs to
     `debian-archive-keyring`, the role does not touch it.
  5. Removes `_init_packages_remove` + `init_packages_remove_extra`
     (purge+autoremove).
  6. `apt-repositories.yml` (below), only with present entries.
  7. Updates the cache: before the first install, a fresh Debian image has no
     index at all.
  8. `apt-cleanup.yml`, install of `_init_packages` + `init_packages_extra`
     (`install_recommends: false`), `upgrade: full` only when `init_apt_upgrade`.
  9. With `init_apt_reboot_if_required` computes `_init_apt_will_reboot`: true if
     `/var/run/reboot-required` exists or the running kernel is not the last of
     `linux-version list` in the order of `linux-version sort`. That list comes
     from `/boot`, so a leftover directory in `/lib/modules` does not count, and
     the full names tell two builds of one version apart (`dkc13.r4`, `r5`).
     `version_sort` fails on such names. The reboot is deferred to a handler (see
     below).
- **apt-repositories.yml** — repositories other than the base ones.
  - **One list.** `_init_apt_repositories_all` = `_init_apt_repositories` (the
    role's own, `vars/main.yml`; today only `state: absent` for what versions
    before 1.7.0 created) + `init_apt_repositories_extra`. A user's entry replaces
    the role's one of the same name. A repository that an optional feature of the
    role needs would be a third part of the same expression, not tasks of its own.
  - **Names.** The name is the file name. Limited to `[a-z0-9-]` for present
    entries: `deb822_repository` maps other characters differently in different
    ansible-core versions. Reserved names protect the systems' own files: the role
    deletes `<name>.*` in `trusted.gpg.d`.
  - **Keys** live in `/etc/apt/keyrings` (the place `sources.list(5)` gives to the
    administrator) and are always referred to by path. `key_text` is written to a
    file by the role, the module would put it into the `.sources`. For `key_url`
    the module picks the extension by the content; that matters, APT 3.2 refuses a
    text key named `.gpg` (Google serves one).
  - **Check.** Every repository whose file or key changed gets an `apt-get update`
    of its own with `APT::Update::Error-Mode=any`. Without it an address that does
    not answer is only a warning, and so is a key that stopped to match while an
    index exists; for a new repository with a wrong key the `apt` module retries
    for 27 s and fails with an empty reason. A repository that fails is taken off
    the host: otherwise the next run would see no change and skip the check. For
    the same reason the check is in `always`: one repository whose key does not
    download must not leave the others unchecked.
  - `python3-debian` (needed by the module) is installed only when missing, and
    only then the cache is updated first: a broken repository must not stop the
    run before the tasks that repair it.
- **apt-cleanup.yml** — gated on `init_apt_kernel_cleanup` (default true),
  runs twice: inside `apt.yml` before the install (a full `/boot` would fail
  the install, and a cleanup placed only after it would never run), and after
  `apt.yml` to drop what the upgrade made obsolete.
  - **Origins.** Kernels are grouped by origin and the
    `init_apt_kernel_versions_keep` (default 2) newest of each origin stay,
    whatever their X.Y lines are. The origin is the first word of the Debian
    package version, with `debNN`/`debNNuN`/`+bN` ignored: `6.12.117-1` → distro,
    `7.3.4-1~bpo13+1` → `bpo`, `7.1.7-1+dkc13.1` → `dkc`. No repo is hardcoded,
    and it keeps working for kernels their repo no longer carries (which is
    why the APT `Origin` field is not used). Two repos whose versions carry no
    distinguishing word share one group.
  - **Packages.** `_init_kernel_pkg_regex` matches versioned
    `linux-{image,headers,modules,binary,base,kbuild,compiler}-*`, optionally
    with a vendor prefix (`dkc-linux-image-*`). `base` and `binary` come from
    the package split in recent Debian kernels.
  - **Always kept on top:** the running kernel; kernels named in
    `_init_packages`/`init_packages_extra` (else an older pin would be purged
    and reinstalled on every run); kernels that installed metapackages depend on
    (purging those would remove `linux-image-amd64` and stop kernel updates).
  - **Incoming kernels.** Requested but not yet installed kernels are looked up
    with `apt-cache` and count towards their origin's N, so the first pass
    frees their slot in advance.
  - An `assert` guard fails the run if the purge set ever targets the running
    kernel.
- **ca.yml** — `init_ca_certificates`, one file per entry in
  `/usr/local/share/ca-certificates`, then `update-ca-certificates`.
  - Validates the list first. One certificate per file: the system tool skips a
    file with more. `validate` of the copy parses it, or a broken one would go
    into the bundle.
  - The store is updated by a task in `always`, not by a handler: later roles may
    need the CA at once, and a broken entry must not keep the good ones, copied
    before it, out of the store for good.
  - `--fresh`, because without it the tool counts only added and removed files. A
    renewed certificate under the same name gets into the bundle, but its hash
    link keeps the old name, and OpenSSL does not find it by the directory.
- **dns.yml** — installs a dhclient hook to stop DHCP from rewriting DNS;
  ensures `systemd-resolved`; renders the DNS-over-TLS drop-in from
  `init_resolved_dns` (notify `restart systemd-resolved`); points
  `/etc/resolv.conf` at the stub resolver; `flush_handlers`; starts the
  service.
- **users.yml** — `%sudo NOPASSWD` via `lineinfile` with `visudo` validate;
  creates `init_users + init_users_extra` (groups appended, optional
  `ssh_keys` via exclusive `authorized_key`); sets root password
  (`init_root_password`, default `!` = login locked); removes root's
  authorized_keys. Then `90-cloud-init-users`:
  - removed only if `ansible_user` is in the `sudo` group or the file does not
    name them; otherwise it stays, with a message, or the role would lose its own
    access half-way;
  - `meta: reset_connection` comes first: classic sudo takes the groups from the
    SSH session, so a group the role has just added does not work yet (sudo-rs on
    Ubuntu reads the database). `when` has no effect on this task.
- **time.yml** — sets `init_time_zone` (hwclock UTC); writes NTP /
  FallbackNTP into `timesyncd.conf` (notify `restart systemd-timesyncd`);
  `flush_handlers`; starts the service.
- **kernel.yml** — sets `GRUB_CMDLINE_LINUX_DEFAULT` from `init_cmdline_linux`
  (in `/etc/default/grub` if present, else drop-in
  `/etc/default/grub.d/90-init-role-cmdline.cfg`); notifies `update grub`;
  records `_init_grub_cmdline_changed`. Then renders the sysfs config
  (`sysfs.conf.j2` → `/etc/sysfs.d/init_role.conf`, notify
  `restart sysfsutils`).
- **sysctl.yml** — removes the obsolete `90-init-role.conf` drop-in; renders
  the persistent file at `init_sysctl_conf_filename` (default
  `99-zz-init-role.conf`); applies each parameter via `ansible.posix.sysctl`
  from `_init_sysctl_parameters` merged with user `init_sysctl_parameters`.
- **hosts.yml** — sets hostname (`init_hostname`, defaults to
  `inventory_hostname`); renders `/etc/hosts` from `hosts.j2`. When
  `init_block_hosts_file` (default true) it toggles the immutable bit
  (`chattr -i` before write, `+i` after) so cloud-init scripts can't drift the
  file; those chattr tasks are `changed_when: false`.
- **ssh.yml** — disables Scaleway `scw-fetch-ssh-keys` if present; forces
  `PermitRootLogin no`, `PasswordAuthentication no`, `X11Forwarding no` in
  `sshd_config` (notify `restart ssh`).
- **mount.yml** — only with `init_block_dev` set. Creates a btrfs filesystem
  (`force: no`), re-gathers facts, mounts by UUID at `init_mount_point`
  (default `/data`) with `compress-force=zstd` and an `ssd` opt when
  `init_block_dev_ssd`, then `btrfs filesystem resize max`.
- **s3.yml** — only with both `init_aws_access_key_id` and
  `init_aws_secret_access_key`. Installs `awscli` + `awscli-plugin-endpoint`
  and writes `~/.aws/{credentials,config}` (mode 0600) under
  `_init_user_info.home`.
- **logs.yml** — renders `journald.conf` from the `init_journald_*` sizes
  (notify `restart systemd-journald`).

## Handlers & reboot

`handlers/main.yml`, in order: `restart ssh`, `update grub`
(`command: update-grub`, regenerates `grub.cfg`), `restart systemd-journald`,
`restart systemd-resolved`, `restart sysfsutils`, `restart systemd-timesyncd`,
`reboot host` (`reboot`, `reboot_timeout: 1200`).

Two facts about handlers drive the reboot design:

1. **Handlers run in definition order, not notification order.** So
   `reboot host` is defined **last** to guarantee it runs after `update grub`
   (and everything else). Keep it last; if you add a handler, put it before
   `reboot host`.
2. **A notified handler fires at the next `meta: flush_handlers` or at
   end-of-play.** Because `dns.yml` (step 5) and `time.yml` (step 7) flush,
   the reboot must only be *notified after step 7*, or it would fire mid-play
   before `kernel.yml` (step 8) rewrote the cmdline / `grub.cfg`.

So the reboot is notified from a **single** decision task at the end of
`tasks/main.yml` that aggregates both triggers — APT
(`_init_apt_will_reboot`, from `apt.yml`) and cmdline change
(`_init_grub_cmdline_changed`, from `kernel.yml`):

```yaml
- name: init | notify reboot host handler
  ansible.builtin.set_fact:
    _init_reboot_required: >-
      {{ (_init_apt_will_reboot | default(false) | bool)
         or (_init_grub_cmdline_changed | default(false) | bool) }}
  changed_when: _init_reboot_required | bool
  notify: reboot host
  tags: ['init', 'init-apt', 'init-kernel']
```

`changed_when` gates the notify (handlers only fire on `changed`); each input
is `| default(false)` so partial runs are safe. `update grub` stays a separate
handler with its own native notify from `kernel.yml`. Do **not** re-add
`notify: reboot host` to `apt.yml`/`kernel.yml` (that resurrects the
two-mechanism inconsistency and the premature-flush reboot).

## Variables worth knowing

Defaults that change behaviour materially (`defaults/main.yml`):

- `init_apt_upgrade` (false) — run `apt upgrade --full`.
- `init_apt_reboot_if_required` (false) — enables reboot-required detection
  (and thus the reboot path).
- `init_apt_kernel_cleanup` (true) — purge stale kernels before the package
  install and after the upgrade; `init_apt_kernel_versions_keep` (2) — how many
  newest kernels to keep per origin (see `apt-cleanup.yml` above).
- `init_cmdline_linux` ("") — kernel cmdline; empty means leave it untouched.
- `init_block_dev` ("") / `init_mount_point` (`/data`) / `init_block_dev_ssd`
  — data-disk mount; empty `init_block_dev` skips `mount.yml`.
- `init_aws_access_key_id` / `init_aws_secret_access_key` — both required to
  run `s3.yml`.
- `init_apt_repositories_extra` ([]) — third-party repositories, fields in
  `README.md`.
- `init_ca_certificates` ([]) — CAs for the system store, fields in `README.md`.
- `init_root_password` (`!`), `init_users` / `init_users_extra`.
- `init_block_hosts_file` (true) — immutable `/etc/hosts`.
- `init_sysctl_parameters`, `init_sysctl_conf_filename`.
- `init_hostname`, `init_time_zone`, `init_resolved_dns`, `init_journald_*`.

## Testing & linting

Molecule runs on virtual machines, Debian 13 and Ubuntu 26.04
([`tests/vm/`](../../tests/vm/README.md)); a missing feature of the harness is
added there, not worked around here. Areas are switched off in
`molecule/shared/base.yml`, each scenario turns on what it covers:

```bash
make -C roles/init/molecule default-vm-test
make -C roles/init/molecule kernel_cleanup-vm-test
```

- **`default`** — the grub, apt, ca and users areas on an image as it boots, with
  an upgrade and a reboot.
  - `prepare` never updates the APT cache: a role that installs before it updates
    has to fail.
  - The repositories are in `default/files/repos`, signed beforehand, and served
    on the VM. `build_repos.sh` rebuilds them all. Each has its own key, so a
    mixed-up key is noticed. Files of the old role point to addresses that do not
    exist: `apt-get update` fails while one of them is left.
  - The CAs are in `default/files/ca`, their keys are thrown away: a certificate
    signed by itself verifies as soon as the store has it. `build_ca.sh` makes
    others. Both ways to the store are checked, the bundle and the hash links.
  - Debian also gets the real DKC kernel, so the scenario needs its server.
  - `side_effect` runs after `verify` and holds what changes the state again or
    has to fail: invalid descriptions, foreign key, dead address, removal, CAs
    that change, break and go, a new build of the running kernel, the sudo cases.
- **`kernel_cleanup`** — `apt-cleanup.yml` with dummy kernels on a `/boot` too
  small for one more. That `/boot` is a tmpfs: no reboot here, and no real kernel.
  `prepare` therefore holds the real kernel packages and upgrades the system
  before it mounts it.
- The other areas have no tests. Validate them by reasoning or by a throwaway
  playbook exercising the relevant Ansible mechanics (handler ordering,
  `set_fact` + `changed_when` + `notify`, `register` of a skipped task, etc.).

Both scenarios carry the `ENABLE_CI` marker, so CI lints the role and runs them
in one job on every PR that touches it.

- `ansible-lint` must stay at zero findings. Don't use `ignore_errors` to
  tolerate a missing service: use `failed_when: <register> is failed and
  <unit stat>.exists`, which still tries units shipped at another path.

Lint command (activate the project's Ansible venv first — its path is in your
local agent config, not in this repo):

```bash
# after activating the venv:
cd roles/init && timeout 90 ansible-lint --offline
```

- Use the project's Ansible venv (never the host's system / `~/.local/bin`
  install). Don't install/upgrade anything in it; ask the operator.
- `--offline` is mandatory in the agent sandbox: with no network egress, plain
  `ansible-lint` hangs *indefinitely* on Galaxy collection-prep (hung, not
  slow). A correct run is ~25s.
- `timeout 90` bounds it; hitting the timeout means something's wrong
  (lock/network) — debug it, don't wait.
- Stale-lock recovery: a `SIGKILL`ed run leaves `<repo-root>/.ansible/.lock`;
  symptom is exit code 4 ("Timeout waiting for another instance … to release
  the lock") or a fresh run that hangs. `rm -f <repo-root>/.ansible/.lock` and
  rerun; don't run concurrent `ansible-lint` instances (they contend on it).

## Gotchas

- **grub-pc install device vs kernel cmdline** are different concerns in
  different files (`grub.yml` vs `kernel.yml`); don't conflate them.
- **`/etc/hosts` is immutable** when `init_block_hosts_file` — any external
  write to it must go through the chattr toggle, which the role handles.
- **`s3.yml` depends on the step-0 `user:` task** for `_init_user_info.home`;
  don't reorder it before that task.
- **Reboot/handler ordering** — see the Handlers & reboot section before
  touching reboot, `update grub`, `flush_handlers`, or handler order.
- **Never commit host data** (absolute local paths, usernames, internal
  hostnames) into this or any repo file — use relative paths/placeholders.
