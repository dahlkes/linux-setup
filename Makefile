SHELL := bash
SCRIPTS := $(shell git ls-files '*.sh' 2>/dev/null || find . -name '*.sh' -not -path './build/*')

.PHONY: help lint test-bootstrap

help: ## list targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-16s %s\n", $$1, $$2}'

lint: ## shellcheck (+ shfmt if installed) on all shell scripts
	shellcheck -x $(SCRIPTS)
	@if command -v shfmt >/dev/null; then shfmt -d -i 2 -ci $(SCRIPTS); else echo "shfmt not installed, skipped"; fi

test-bootstrap: ## dry-run lib/bootstrap.sh for every machine type
	@for m in wsl laptop pi-kiosk pi-server; do \
	  echo "--- $$m"; GITHUB_USER=test ./lib/bootstrap.sh --dry-run $$m || exit 1; \
	done
