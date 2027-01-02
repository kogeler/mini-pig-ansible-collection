# Changelog

Changes of the `kogeler.mini_pig` collection, all roles, newest first. For
versions before 1.6.0 see the
[merged pull requests](https://github.com/kogeler/mini-pig-ansible-collection/pulls?q=is%3Apr+is%3Amerged).

## 1.8.0

### `init`

- Added `init_ca_certificates`: CAs the whole system trusts, as a list, for
  internal services with a CA of their own. Area `ca`, tag `init-ca`, switch
  `init_flow_control_ca`. Nothing changes for a host without the list. See the
  [README](roles/init/README.md#cas-of-the-system) of the role.

## 1.7.0

### `init`

- Added `init_apt_repositories_extra`: any APT repositories as a list. Keys go to
  `/etc/apt/keyrings` and are bound to their repository; `state: absent` removes
  a repository; a changed repository that does not work fails the role with the
  message of APT. See the new [README](roles/init/README.md) of the role. Needs
  ansible-core 2.15.
- Removed the xanmod kernel (`init_apt_xanmod_kernel_enable`,
  `init_apt_xanmod_kernel`, `init_apt_xanmod_kernel_apt_gpg_url`) and the Google
  Cloud CLI (`init_apt_google_cloud_sdk_enable`). The variables have no effect
  any more. The repository files and keys are removed from the hosts, installed
  packages stay: a host on an xanmod kernel keeps it without updates. Both can be
  added back as entries of the list.
- The role no longer removes the packages `linux-xanmod`, `linux-xanmod-x64v1`,
  `google-cloud-sdk` and `google-cloud-cli`.
- Fixed: the role failed on a Debian image without an APT index.
- Fixed: the reboot decision (`init_apt_reboot_if_required`) did not see a new
  build of the same kernel version, and a leftover directory in `/lib/modules`
  rebooted the host on every run. It now compares full names of the kernels in
  `/boot`: a host with a newer build waiting reboots on the next run.
- Fixed: the role removed the cloud-init sudo file even when it was the only
  source of rights of the Ansible user, and lost access half-way. The file now
  stays until the user is in the `sudo` group. The users area reconnects to the
  host on every run.
- Added `linux-base` to the installed packages, and `python3-debian` on hosts with
  added repositories.

### Tests

- `init` is tested on virtual machines, Debian 13 and Ubuntu 26.04.
- VM harness: `ansible_user` is set, `<scenario>-vm-side-effect` runs that step
  alone.

## 1.6.0

### `iptables`

- Added `iptables_input_rules` and `iptables_output_rules`: ordered rules for
  connections to and from the host, with the same fields as
  `iptables_forward_rules`.
- Added rule fields: `action` (accept, drop, reject), `icmp_type`, `negate`,
  `state`, `match` (a condition in the syntax of the backend), `comment`,
  `log_prefix`. `protocol` takes any protocol, not only `tcp` and `udp`.
- Added `iptables_rules_log_limit`: how often a rule with `log_prefix` logs.
- Changed how the scoped iptables backend applies its rules: in one transaction
  per table instead of one by one. Until now every apply, including the one of
  the timer, opened closed ports for about 0.1 s. The resulting rules are the
  same, hosts need no preparation.
- Fixed: a rule iptables refuses no longer leaves the chains half filled. The
  play fails before the new rules reach the disk or the kernel.
- Fixed: a host moving from `iptables-persistent` is no longer open for some
  seconds between the removal of the old rules and the first apply.
- The `hashlimit` buckets of the ping limit now have the limit in their name
  (`icmp-req-10`).
