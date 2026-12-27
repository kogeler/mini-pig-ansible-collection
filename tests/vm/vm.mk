# VM targets for a role's molecule/Makefile; usage and variables: README.md.
#
#   <scenario>-vm-test       fresh VMs, the whole scenario, VMs removed on success
#   <scenario>-vm-converge   also prepare, idempotence, verify: on the VMs as they are
#   <scenario>-vm-up         start the VMs, write their SSH config
#   <scenario>-vm-destroy    remove them, also what an interrupted run left
#   <scenario>-vm-status
#   vm-destroy               remove the VMs of every scenario of the role
#
# In a GitHub Actions job the runner itself is the test host, as `ubuntu2604`.

VM_DIR  := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
VM_ROLE := $(abspath $(dir $(abspath $(firstword $(MAKEFILE_LIST))))/..)

MOLECULE    ?= molecule
VAGRANT     ?= vagrant
VIRSH       ?= virsh -c qemu:///system
# A subset of the platforms of base.yml, e.g. "debian13 debian12"; empty: all.
VM_MACHINES ?=
export VM_MEM_MB ?= 1024
export VM_CPUS   ?= 2

VM_CI         := $(filter true,$(GITHUB_ACTIONS))
VM_USED       := $(if $(VM_CI),ubuntu2604,$(VM_MACHINES))
VM_ALL        := $(shell sed -n 's/^  - name: //p' $(VM_DIR)/base.yml)
VM_SCENARIOS  := $(patsubst $(VM_ROLE)/molecule/%/molecule.yml,%,$(wildcard $(VM_ROLE)/molecule/*/molecule.yml))
# Concurrent Vagrant processes lock each other out (they share ~/.vagrant.d).
VM_LOCK       = flock $(VM_STATE_ROOT)/lock
VM_STATE_ROOT := $(or $(XDG_CACHE_HOME),$(HOME)/.cache)/molecule-vm
# Names a checkout's own VMs, so that two checkouts do not share them.
VM_CHECKOUT   := $(shell printf %s '$(VM_ROLE)' | cksum | cut -d' ' -f1)

VM_BASES := -c $(VM_DIR)/base.yml $(if $(wildcard $(VM_ROLE)/molecule/shared/base.yml),-c molecule/shared/base.yml)

vm_id    = $(notdir $(VM_ROLE))-$1-$(VM_CHECKOUT)
vm_state = $(VM_STATE_ROOT)/$(call vm_id,$1)
# $1: scenario, $2: action. A subset of the machines goes in as a config:
# `--limit` is not accepted by every action.
vm_molecule = cd $(VM_ROLE) && $(MOLECULE) $(VM_BASES) $(if $(VM_USED),-c $(call vm_state,$1)/platforms.yml) $2 -s $1
vm_platforms = $(if $(VM_USED),printf 'platforms:\n' > $(call vm_state,$1)/platforms.yml; printf '  - name: %s\n' $(VM_USED) >> $(call vm_state,$1)/platforms.yml,true)

.PHONY: vm-preflight
vm-preflight:
	@$(VIRSH) uri >/dev/null 2>&1 \
	  || { echo "ERROR: libvirt does not answer on qemu:///system (libvirtd running? user in the libvirt group?)" >&2; exit 1; }
	@$(VAGRANT) plugin list 2>/dev/null | grep '^vagrant-libvirt ' >/dev/null \
	  || { echo "ERROR: vagrant with the vagrant-libvirt plugin is needed" >&2; exit 1; }
	@[ -r /dev/kvm ] && [ -w /dev/kvm ] \
	  || { echo "ERROR: /dev/kvm is missing or not accessible (user in the kvm group?)" >&2; exit 1; }

define VM_SCENARIO_TARGETS
.PHONY: $(foreach a,up destroy status test prepare converge idempotence verify,$1-vm-$a)

$1-vm-%: export VM_PREFIX := $(call vm_id,$1)_
$1-vm-%: export VM_SSH_CONFIG := $(call vm_state,$1)/ssh-config
$1-vm-%: export VAGRANT_DOTFILE_PATH := $(call vm_state,$1)/vagrant
$1-vm-%: export MOLECULE_EPHEMERAL_DIRECTORY := $(call vm_state,$1)/molecule

ifneq ($(VM_CI),)
$1-vm-up:
	bash $(VM_DIR)/runner.sh $(call vm_state,$1)/ssh-config $(VM_USED)
$1-vm-destroy $1-vm-status:
	@echo "The runner is the test host: nothing to do"
else
# --no-tty: progress bars would flood a log.
$1-vm-up: vm-preflight
	mkdir -p $(call vm_state,$1)
	cd $(VM_DIR) && $(VM_LOCK) $(VAGRANT) up --no-tty --provider=libvirt $(VM_MACHINES)
	cd $(VM_DIR) && $(VAGRANT) ssh-config $(VM_MACHINES) > $(call vm_state,$1)/ssh-config
# Vagrant may not know a domain of an interrupted `up`; its next `up` then
# fails with "Volume for domain is already created".
$1-vm-destroy: vm-preflight
	mkdir -p $(call vm_state,$1)
	-cd $(VM_DIR) && $(VM_LOCK) $(VAGRANT) destroy --force
	@for m in $(VM_ALL); do \
	  d=$(call vm_id,$1)_$$$$m; \
	  if $(VIRSH) dominfo $$$$d >/dev/null 2>&1; then \
	    $(VIRSH) destroy $$$$d >/dev/null 2>&1 || true; \
	    $(VIRSH) undefine --nvram $$$$d >/dev/null || exit 1; \
	  fi; \
	  if $(VIRSH) vol-info --pool default $$$$d.img >/dev/null 2>&1; then \
	    $(VIRSH) vol-delete --pool default $$$$d.img >/dev/null || exit 1; \
	  fi; \
	done
	rm -rf $(call vm_state,$1)
$1-vm-status:
	cd $(VM_DIR) && $(VAGRANT) status
endif

$1-vm-test:
	$$(MAKE) $1-vm-destroy
	$$(MAKE) $1-vm-up
	@$(call vm_platforms,$1)
	$(call vm_molecule,$1,test)
	$$(MAKE) $1-vm-destroy

$(foreach a,prepare converge idempotence verify,$1-vm-$a): $1-vm-%:
	@$(call vm_platforms,$1)
	$(call vm_molecule,$1,$$*)
endef

.PHONY: vm-destroy
vm-destroy: $(VM_SCENARIOS:%=%-vm-destroy)

$(foreach s,$(VM_SCENARIOS),$(eval $(call VM_SCENARIO_TARGETS,$s)))
