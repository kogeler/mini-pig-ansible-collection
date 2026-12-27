## Molecule targets for the init role, on virtual machines (tests/vm/).
##
##   <scenario>-vm-<action>
##
## Scenarios: default (repositories, reboot, users), kernel_cleanup
## Actions:   test up prepare converge idempotence verify side-effect status
##            destroy; `vm-destroy` for all
##
##   make default-vm-test
##   make kernel_cleanup-vm-test VM_MACHINES=ubuntu2604
##   make default-vm-up default-vm-prepare default-vm-converge default-vm-verify

.DEFAULT_GOAL := help

.PHONY: help
help:
	@sed -n 's/^## \{0,1\}//p' $(firstword $(MAKEFILE_LIST))

VM_MACHINES ?= debian13 ubuntu2604

include ../../../tests/vm/vm.mk
