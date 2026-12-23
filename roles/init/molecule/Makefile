MOLECULE ?= molecule

THIS_DIR := $(dir $(abspath $(firstword $(MAKEFILE_LIST))))
ROLE_DIR := $(abspath $(THIS_DIR)..)
BASE_CONFIG := molecule/shared/base.yml

.DEFAULT_GOAL := help

.PHONY: help
help:
	@echo "Molecule wrapper targets for the init role."
	@echo ""
	@echo "  default-podman-<action>  apt area: sources, packages, old-kernel cleanup on a full /boot"
	@echo ""
	@echo "Actions: test create converge verify idempotence destroy login reset prepare check"

default-podman-%:
	cd $(ROLE_DIR) && $(MOLECULE) -c $(BASE_CONFIG) $* -s default
