.DEFAULT_GOAL := help

help: ## List the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F ':.*## ' '{printf "  %-12s %s\n", $$1, $$2}'

build: ## Build out/manzolo.img, out/vmlinuz, out/initrd.img (Docker as builder)
	@scripts/build.sh

run: ## Boot the image in QEMU on this terminal (quit: poweroff, or Ctrl-A X)
	@scripts/qemu.sh run

boot-time: ## Boot headless, print the measured boot time, fail if over BOOT_BUDGET_MS
	@scripts/boot-time.sh

clean: ## Remove out/
	rm -rf out

.PHONY: help build run boot-time clean
