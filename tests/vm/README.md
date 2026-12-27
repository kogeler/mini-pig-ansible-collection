# VM harness

Runs a role's Molecule scenarios on virtual machines (Vagrant + libvirt)
instead of Podman containers. Use it when a role touches the kernel: firewall
bridging, modules, sysctls, AppArmor. A container shares the host's kernel, a VM
has the one of its distro.

Molecule does not create the machines. `vm.mk` starts them, writes their SSH
config, and Molecule connects to them as to existing hosts. In a GitHub Actions
job the runner itself is the host, reached over SSH as `ubuntu2604`.

| File | Purpose |
|---|---|
| `base.yml` | Molecule base config: driver, platforms (also the list of VMs), connection |
| `Vagrantfile` | The VMs |
| `vm.mk` | Make targets for a role |
| `runner.sh` | Makes a GitHub Actions runner the test host; refuses to run anywhere else |

## Switch a role to it

1. In `roles/<role>/molecule/Makefile`:

   ```make
   include ../../../tests/vm/vm.mk
   ```

2. Remove `driver` and `platforms` from the role's Molecule configs. What a
   `Dockerfile.j2` installed goes to `prepare.yml`.
3. Create an empty `roles/<role>/molecule/ENABLE_VM`: CI then runs the
   scenarios that have `ENABLE_CI` through this harness.

Hosts are named after the platforms: `debian13`, `ubuntu2604`, `debian12`.
Playbooks use `hosts: all`. The harness config is merged first, then
`molecule/shared/base.yml` if the role has one, then the scenario.

Another repository can copy this directory as it is: nothing in it names a role
or this collection.

## Targets

`<scenario>` is the directory name under `molecule/`.

| Target | What it does |
|---|---|
| `<scenario>-vm-test` | Fresh VMs, the whole scenario, VMs removed on success and kept on failure |
| `<scenario>-vm-up` | Start the VMs |
| `<scenario>-vm-prepare`, `-converge`, `-idempotence`, `-verify` | One Molecule action on the running VMs |
| `<scenario>-vm-status` | Show the VMs |
| `<scenario>-vm-destroy` | Remove them, also what an interrupted run left |

| Variable | Default | Meaning |
|---|---|---|
| `VM_MACHINES` | all | Subset of the platforms, e.g. `VM_MACHINES="debian13 debian12"` |
| `VM_MEM_MB` | `1024` | Memory of each VM |
| `VM_CPUS` | `2` | vCPUs of each VM |

Each scenario of each checkout has VMs of its own, so scenarios can run at the
same time. State is in `~/.cache/molecule-vm/`.

## Requirements

KVM, libvirt on `qemu:///system`, Vagrant with the `vagrant-libvirt` plugin, a
user in the `libvirt` and `kvm` groups, and `molecule` on `PATH`.

## Limits

- CI covers Ubuntu 26.04 only. Run the Debian machines locally.
- A runner cannot be rolled back: each scenario needs a CI job of its own.
- A role that drops new connections on the management interface keeps working
  only through the SSH connection already open (30 minutes).
