# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Provisioning for Stefan's machines (layers 0–1: disk, OS, bootloader, `/etc`, system services). The user
layer (packages, dotfiles, secrets) is the **separate private chezmoi repo** `~/projects/myLinuxConfig`,
which has its own CLAUDE.md. This repo is **public**: never put secrets, tokens, private keys or
passwords in it (disk passwords are typed interactively; the Pi deploy key is copied from `~/.ssh` at
flash time).

The full design and roadmap are in `docs/roadmap.md`.

## Commands

- `make lint` runs shellcheck on all `*.sh`, plus shfmt (`-i 2 -ci`) if it is installed.
- `make test-bootstrap` dry-runs `lib/bootstrap.sh` for every machine type. A single one:
  `GITHUB_USER=test ./lib/bootstrap.sh --dry-run pi-server`.
- `make test-laptop` validates `envs/laptop/archinstall.json` and renders it for a 512n and a 4Kn disk
  (`envs/laptop/install.sh --dry-run framework13` prints the rendered config). `make test` runs all of
  the above.
- `make vm ISO=<archlinux.iso>` boots a QEMU/OVMF test VM with the repo shared in (see
  `envs/laptop/README.md`). Nothing in `envs/laptop/steps/` can run outside the real system or a VM.

## Laptop env conventions

- `post-install.sh` runs `steps/NN-name.sh` in order, each sourced in its own subshell with
  `lib/common.sh`, `envs/laptop/lib.sh` and the host file loaded. Line 2 of a step is its `--list`
  description; a `# manual` line makes it run only when named. Steps must be idempotent.
- Write files with `put` / `put_block` (they set `PUT_CHANGED`; don't pipe into them, that runs them in a
  subshell). Kernel parameters only via `cmdline <step> …` (a limine-entry-tool drop-in); anything that needs an initramfs/UKI/Limine
  rebuild calls `mark_boot_dirty`, and `boot_apply` runs once at the end.
- A step declares its packages in its header (`# pkgs:` / `# aur:`) and calls `step_packages`; repo packages
  of all selected steps are installed up front in one transaction. AUR packages that trigger a rebuild
  (limine-mkinitcpio-hook) are installed inside their step, after the config they need exists.
- In steps, use `if …; then …; fi` instead of `cond && action`: a false condition on a step's last line
  would fail the whole run.
- Never pipe into `grep -q`: it exits at the first match, the writer dies of SIGPIPE, and with
  `pipefail` the condition comes out false. Use `grep … >/dev/null`, or grep a variable via `<<<`.

## Architecture

- Environments: `wsl`, `laptop` (Arch); `pi-kiosk` (Pi 2B), `pi-server` (Pi 1) on Raspberry Pi OS Lite
  32-bit (armhf). The Pis are not Arch because the Pi 1 is ARMv6 and Pi Connect needs RPi OS. The Pi 1
  has 512 MB RAM, so it runs no containers.
- `envs/<env>/` holds the reusable recipe per provisioning method (WSL image build, archinstall config +
  post-install, Pi flash + cloud-init roles). `hosts/<name>.env` holds a concrete machine (`ENV`, `MACHINE`,
  `HOST`, role vars) and is loaded with `load_host` from `lib/common.sh`. Use `HOST`, not `HOSTNAME` (that
  would shadow the bash variable).
- Every environment ends in `lib/bootstrap.sh <machine>`. It hands over to myLinuxConfig via
  `chezmoi init --apply --promptChoice "Machine type=<machine>"`. It must stay **self-contained** (it
  doesn't source `common.sh`) because it is run via `curl | bash`. Its `--prompt*` texts must match the
  prompts in myLinuxConfig `home/.chezmoi.toml.tmpl` exactly.
- Machine types live in three places that must stay in sync: `MACHINES` in `lib/bootstrap.sh`, the
  `machine` choice list in myLinuxConfig `home/.chezmoi.toml.tmpl`, and the layer selection in myLinuxConfig
  `run_onchange_before_10-packages.sh.tmpl`.
- Software is added in myLinuxConfig `packages.yaml`, never here. Anything needing root or `/etc` belongs
  here, not in chezmoi.

## Handbook

The user-facing handbook (German, MkDocs) is the private repo `~/projects/myLinuxDocs`
(`dahlkes/linux-docs`). When a step, command or behaviour changes here, update the matching chapter there
(mostly `docs/02-vorbereitung/`, `03-installation/`, `04-system/`, `08-backup/`) and run `make build`.
Keep private details out of this public repo; they may go in the handbook.
