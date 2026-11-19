SHELL := bash
# Tracked and new (untracked, not ignored) scripts, so new files are linted before their first commit.
SCRIPTS := $(shell git ls-files -co --exclude-standard '*.sh' 2>/dev/null || find . -name '*.sh' -not -path './build/*')
LAPTOP_HOST ?= framework13

.PHONY: help lint test test-bootstrap test-laptop vm secrets

help: ## list targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-16s %s\n", $$1, $$2}'

lint: ## shellcheck (+ shfmt if installed) on all shell scripts
	shellcheck -x $(SCRIPTS)
	@if command -v shfmt >/dev/null; then shfmt -d -i 2 -ci $(SCRIPTS); else echo "shfmt not installed, skipped"; fi

test: lint test-bootstrap test-laptop ## everything that runs without a VM

test-bootstrap: ## dry-run lib/bootstrap.sh for every machine type
	@for m in wsl laptop pi-kiosk pi-server; do \
	  echo "--- $$m"; GITHUB_USER=test ./lib/bootstrap.sh --dry-run $$m || exit 1; \
	done

test-laptop: ## validate archinstall.json and render it for 512n and 4Kn disks
	python3 -I -m json.tool envs/laptop/archinstall.json >/dev/null
	./envs/laptop/install.sh --dry-run $(LAPTOP_HOST) >/dev/null
	SECTOR_SIZE=4096 DISK_BYTES=1000204886016 ./envs/laptop/install.sh --dry-run $(LAPTOP_HOST) >/dev/null
	./envs/laptop/post-install.sh --list --host $(LAPTOP_HOST)
	@echo "laptop config ok"

vm: ## boot the QEMU/OVMF test VM (ISO=… to install, RESET=1 for a fresh disk, SECUREBOOT=1 for the Secure Boot VM; docs/vm-test.md)
	./envs/laptop/vm.sh $(if $(ISO),--iso $(ISO)) $(if $(RESET),--reset) $(if $(SECUREBOOT),--secureboot)

secrets: ## scan the repo and its history for secrets (needs gitleaks)
	gitleaks git --redact --no-banner .
