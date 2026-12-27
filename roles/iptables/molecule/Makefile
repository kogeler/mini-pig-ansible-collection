## Molecule targets for the iptables role, on virtual machines (tests/vm/).
##
##   <scenario>-vm-<action>
##
## Scenarios: default, nftables, scoped_migration, forward_iptables,
##            forward_nftables
## Actions:   test up prepare converge verify status destroy; `vm-destroy` for all
##
##   make default-vm-test
##   make nftables-vm-test VM_MACHINES=debian12
##   make default-vm-up default-vm-converge default-vm-verify

.DEFAULT_GOAL := help

.PHONY: help
help:
	@sed -n 's/^## \{0,1\}//p' $(firstword $(MAKEFILE_LIST))

include ../../../tests/vm/vm.mk

# -- Regression guard ---------------------------------------------------------
#
# DO NOT remove `_guard` or weaken these env-var checks. They exist
# because in a previous round somebody (an agent — me) pinned
# ANSIBLE_COLLECTIONS_PATH and GIT_DIR=/dev/null in this Makefile to
# "fix" a Molecule discovery issue. The "fix" silently caused Molecule
# to test a stale collection cached under that override path instead of
# the in-tree role — green CI, broken code in production. See
# roles/iptables/AGENTS.md pitfall P5 for the doc-backed reasoning.
#
# If you find yourself wanting to set ANSIBLE_COLLECTIONS_PATH or
# GIT_DIR here as a workaround, STOP. The canonical workflow is
# `cd <role> && molecule …` — ansible-compat auto-discovers the
# collection from galaxy.yml. If discovery is failing, fix the
# invocation, not the environment.

.PHONY: _guard
_guard:
	@if [ -n "$$ANSIBLE_COLLECTIONS_PATH" ]; then \
	    echo ""; \
	    echo "ERROR: ANSIBLE_COLLECTIONS_PATH is set in the environment."; \
	    echo ""; \
	    echo "This breaks ansible-compat's collection auto-discovery from"; \
	    echo "galaxy.yml and causes Molecule to test a stale checkout from"; \
	    echo "the override path instead of the in-tree role."; \
	    echo "Unset it and retry. See roles/iptables/AGENTS.md pitfall P5."; \
	    echo ""; \
	    exit 1; \
	fi
	@if [ -n "$$GIT_DIR" ]; then \
	    echo ""; \
	    echo "ERROR: GIT_DIR is set in the environment."; \
	    echo ""; \
	    echo "This masks the git state ansible-compat reads when locating"; \
	    echo "galaxy.yml. Unset it. See roles/iptables/AGENTS.md pitfall P5."; \
	    echo ""; \
	    exit 1; \
	fi

$(foreach s,$(VM_SCENARIOS),$(foreach a,test prepare converge idempotence verify,$s-vm-$a)): _guard
