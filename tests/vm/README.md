# VM harness

Runs a role's Molecule scenarios on virtual machines (Vagrant + libvirt)
instead of Podman containers. Use it when a role touches the kernel: firewall
bridging, modules, sysctls, AppArmor. A container shares the host's kernel, a VM
has the one of its distro.

Molecule does not create the machines. `vm.mk` starts them, writes their SSH
config, and Molecule connects to them as to existing hosts. CI runs the same VMs
with the same command: one job per role, its scenarios one after another, each on
fresh VMs of all platforms at once.

| File | Purpose |
|---|---|
| `base.yml` | Molecule base config: driver, platforms (also the list of VMs), connection |
| `Vagrantfile` | The VMs |
| `vm.mk` | Make targets for a role |
| `runner.sh` | Installs the requirements on a GitHub Actions runner; refuses to run anywhere else |

## Switch a role to it

1. In `roles/<role>/molecule/Makefile`:

   ```make
   include ../../../tests/vm/vm.mk
   ```

2. Remove `driver` and `platforms` from the role's Molecule configs. What a
   `Dockerfile.j2` installed goes to `prepare.yml`.
3. Create an empty `roles/<role>/molecule/ENABLE_VM`: CI then runs the
   scenarios that have `ENABLE_CI` through this harness, in one job. A new
   scenario makes that job longer, not the list of jobs.

Hosts are named after the platforms: `debian13`, `ubuntu2604`, `debian12`.
Playbooks use `hosts: all`. `ansible_user` is `vagrant`, tasks run as root
(`become`). The harness config is merged first, then
`molecule/shared/base.yml` if the role has one, then the scenario.

Set `VM_MACHINES`, `VM_MEM_MB` or `VM_CPUS` before the `include` to change the
defaults for a role. The images are the same for all roles.

## Extend it

The harness is shared. Mandatory for every change a role needs:

- What a role misses is added here as a setting. No copy of the harness and no
  workaround in the role.
- The default keeps the behaviour of the other roles, and nothing here names a
  role.
- The setting goes into the tables below. The scenarios of all roles with
  `ENABLE_VM` have to pass; CI runs them when `tests/vm/` changes.

## Use it in another repository

Nothing here names a role or this collection, but `vm.mk` expects the layout
`<role>/molecule/{Makefile,<scenario>/molecule.yml}`. Copy the directory, and in
CI run `runner.sh`, then `make -C <role>/molecule <scenario>-vm-test` for each
scenario (here: `.github/workflows/molecule.yml`).

## Targets

`<scenario>` is the directory name under `molecule/`.

| Target | What it does |
|---|---|
| `<scenario>-vm-test` | Fresh VMs, the whole scenario, VMs removed on success and kept on failure |
| `<scenario>-vm-up` | Start the VMs |
| `<scenario>-vm-prepare`, `-converge`, `-idempotence`, `-verify`, `-side-effect` | One Molecule action on the running VMs |
| `<scenario>-vm-status` | Show the VMs |
| `<scenario>-vm-destroy` | Remove them, also what an interrupted run left |
| `vm-destroy` | The same for every scenario of the role |

| Variable | Default | Meaning |
|---|---|---|
| `VM_MACHINES` | all | Subset of the platforms, e.g. `VM_MACHINES="debian13 debian12"` |
| `VM_MEM_MB` | `1024` | Memory of each VM |
| `VM_CPUS` | `2` | vCPUs of each VM |

Each scenario of each checkout has VMs of its own; state is in
`~/.cache/molecule-vm/`. Still run one scenario at a time: every Molecule start
reinstalls the collection into the user's `~/.ansible/collections`.

## Requirements

KVM, libvirt on `qemu:///system`, Vagrant with the `vagrant-libvirt` plugin, a
user in the `libvirt` and `kvm` groups, and `molecule` on `PATH`.

## Limits

- A role that drops new connections on the management interface keeps working
  only through the SSH connection already open (30 minutes).
