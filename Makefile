.DEFAULT_GOAL := help

# Which flavour to build and boot: a directory under rootfs/profiles/.
PROFILE ?= shell
export PROFILE

help: ## List the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F ':.*## ' '{printf "  %-12s %s\n", $$1, $$2}'

build: ## Build out/$(PROFILE)/: disk.img, vmlinuz, initrd.img (PROFILE=shell)
	@scripts/build.sh

run: ## Boot the image in QEMU on this terminal (quit: poweroff, or Ctrl-A X)
	@scripts/qemu.sh run

boot-time: ## Boot headless, print the measured boot time, fail if over the budget of the profile
	@scripts/boot-time.sh

clean: ## Remove out/
	rm -rf out

.PHONY: help build run boot-time clean
