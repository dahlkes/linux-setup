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
