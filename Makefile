.DEFAULT_GOAL := help

# Which flavour to build and boot: a directory under rootfs/profiles/.
PROFILE ?= shell
export PROFILE
# And what is underneath: debian, or (for dms) ubuntu or arch.
BASE ?= debian
export BASE

help: ## List the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F ':.*## ' '{printf "  %-12s %s\n", $$1, $$2}'

build: ## Build out/$(PROFILE)/: disk.img, vmlinuz, initrd.img (PROFILE=shell)
	@scripts/build.sh

run: ## Boot the image in QEMU on this terminal (quit: poweroff, or Ctrl-A X)
	@scripts/qemu.sh run

boot-time: ## Boot headless, print the measured boot time, fail if over the budget of the profile
	@scripts/boot-time.sh

screenshot: ## Boot a graphical profile headless and save out/$(PROFILE)/screen.png
	@scripts/qemu.sh shot

tour: ## Boot PROFILE, type in it and save the pictures of docs/screenshots/
	@scripts/tour.sh

sheet: ## The identity and the pictures of both graphical profiles on one page, out/sheet.html
	@scripts/sheet.py

vm: ## Create and start the libvirt VM for PROFILE (shows up in virt-manager)
	@scripts/libvirt.sh create

vm-screenshot: ## Save a screenshot of the running libvirt VM in out/$(PROFILE)/vm.png
	@scripts/libvirt.sh shot

vm-rm: ## Stop and remove the libvirt VM for PROFILE (out/ is kept)
	@scripts/libvirt.sh remove

vhd: ## Make out/$(PROFILE)/vhd/*.vhd.vtoy: PROFILE as a disk file that Ventoy boots on a real PC
	@scripts/vhd.sh

vhd-test: ## Start a copy of that disk file in QEMU and answer its first questions as a person would
	@BASE=$(BASE) PROFILE=$(PROFILE) scripts/vhd-test.sh

iso: ## Make out/$(PROFILE)/iso/*.iso: PROFILE as a live ISO for BIOS and UEFI (DVD, USB stick, Ventoy)
	@scripts/iso.sh

install-test: ## Install the ISO of PROFILE on an empty disk in QEMU, then boot that disk (BIOS, UEFI)
	@scripts/install-test.sh out/$(PROFILE)/iso/*-$(PROFILE)-$(file < VERSION).iso

package: ## Make out/packages/*.deb: our own files, one package per profile, for an APT repository
	@scripts/package.sh

clean: ## Remove out/
	rm -rf out

.PHONY: help build run boot-time screenshot tour sheet vm vm-screenshot vm-rm vhd vhd-test iso install-test package clean
