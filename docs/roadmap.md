# Plan: myLinuxSetup – one place to get the image or setup for each environment

## Context

`~/projects/myLinuxConfig` (chezmoi, private) already manages `$HOME`: dotfiles, package layers
(`home/.chezmoidata/packages.yaml`, installed by `run_onchange_before_10-packages.sh.tmpl` via paru),
user services, and the machine types `wsl` and `laptop`. It assumes Arch is **already installed**
(`install.sh` starts with `pacman`).

What's missing is everything *before* that point: going from bare metal, Windows or an SD card to a booted
OS that can run chezmoi. `myLinuxSetup` (currently empty, public on GitHub) fills that gap. For each
environment it produces an artifact (WSL image, archinstall config, Pi boot files) plus one shared bootstrap
that hands over to `myLinuxConfig`.

**Decisions made with you**
- Package lists stay in myLinuxConfig. It is the only place where software gets added.
- Environments: `wsl` (Arch WSL2), `laptop` (Arch + niri, LUKS + btrfs + snapper + Limine), `pi-kiosk` (Pi 2B,
  Raspberry Pi OS Lite 32-bit, labwc + Chromium kiosk on a URL, Pi Connect), `pi-server` (Pi 1, RPi OS Lite,
  Syncthing + Tailscale natively, no containers because it only has 512 MB RAM).
- Hosting: GitHub. `myLinuxSetup` is public and contains no secrets, so CI is unlimited and fetches need no
  token. `myLinuxConfig` stays private.

## Responsibility boundary (the core rule)

| Layer | Repo | Owns |
|---|---|---|
| 0 Provision | myLinuxSetup | disk, partitions, LUKS, bootloader, base OS, hostname, user, locale |
| 1 System | myLinuxSetup | `/etc` config, system services (snapper, sshd, tailscaled, kiosk autologin, wsl.conf) |
| 2 User | myLinuxConfig | packages (layers), dotfiles, user services, secrets |

Handover: `lib/bootstrap.sh <machine>` installs git and chezmoi, then runs
`chezmoi init --apply --promptChoice "Machine type=<machine>" <config repo>`.

## Repo layout (myLinuxSetup)

```
README.md  CLAUDE.md  Makefile
lib/
  common.sh            # logging, distro detection (arch|raspbian), require_root, etc.
  bootstrap.sh         # stage 2 handover to chezmoi (pacman or apt/get.chezmoi.io)
envs/
  wsl/      Containerfile, wsl.conf, wsl-distribution.conf, oobe.sh   -> build/arch-wsl.wsl
  laptop/   archinstall.json (no creds), post-install.sh, steps/NN-*.sh -> run from Arch ISO
  nas/      runbook + compose files (rest-server, Syncthing, ntfy)       -> Synology Container Manager
  pi/       image.env (pinned RPi OS Lite armhf URL + sha256), user-data.tmpl (cloud-init),
            roles/kiosk.sh, roles/server.sh, flash.sh
hosts/<name>.env       # per-machine vars: ENV, MACHINE, HOSTNAME, USER, KIOSK_URL, ...
.github/workflows/ci.yml
```

`hosts/*.env` holds the concrete machines (e.g. `hosts/pi2b-kitchen.env` → `ENV=pi ROLE=kiosk`). `envs/` holds
the reusable recipes. Adding a machine means adding one `.env` file.

## Per-environment workflow

**WSL**: `make wsl` builds a rootfs from `archlinux:base` in podman/docker. It bakes in `wsl.conf`
(systemd, default user), pacman keyring init and an OOBE script (WSL ≥2.4 `.wsl` format). The OOBE script
creates the user and offers to run `bootstrap.sh wsl`. Install it on Windows with
`wsl --install --from-file arch-wsl.wsl`. CI publishes it as a GitHub Release asset on tag `v*`.
Move `run_onchange_after_30-wsl-conf.sh.tmpl` from myLinuxConfig into the image (it is layer 1).

**Laptop** (full design: `docs/laptop-concept.md`): Boot the official Arch ISO, then run
`archinstall --config-url https://raw.githubusercontent.com/dahlkes/linux-setup/main/envs/laptop/archinstall.json`.
The config sets a 2 GiB ESP and one LUKS2 container with btrfs subvolumes
`@ @home @snapshots @home_snaps @var_log @pkg @swap`, **Limine** (bootable snapshots via
`limine-snapper-sync`, clean Secure Boot via `sbctl`), `linux` + `linux-lts`, zram and NetworkManager. The
disk password is entered interactively and never stored. Then `post-install.sh` runs idempotent steps
(`envs/laptop/steps/NN-*.sh`): snapper + `snap-pac`, swapfile and suspend-then-hibernate, Plymouth and the
boot look, Framework tweaks, Secure Boot (manual), firewalld zones + Tailscale + sysctl hardening, greetd
autologin into niri, NFS automounts from the NAS over Tailscale, phone support (v4l2loopback, adb), the
maintenance timers, and finally `bootstrap.sh laptop`.

**NAS** (`envs/nas/`): no provisioning, but a runbook for the Synology baseline (Tailscale only, 2FA,
immutable snapshots, offsite Hyper Backup) and compose files for rest-server (append-only restic target),
Syncthing hub and ntfy. No secrets in the repo.

**Phone**: a manual, checklisted runbook `docs/phone.md` (KDE Connect, Quick Share, scrcpy, DAVx5,
Tailscale).

**Raspberry Pi**: `make pi HOST=pi2b-kitchen DEV=/dev/sdX` (from WSL via usbipd or on the laptop) does this:
1. downloads and verifies the pinned official RPi OS Lite armhf image (cached in `build/`)
2. writes it to the SD card
3. renders `user-data` (cloud-init on Trixie-based RPi OS: hostname, user, SSH pubkey, Wi-Fi, locale) into
   the boot partition
4. copies the role script and the **read-only deploy key** for myLinuxConfig (kept locally in
   `~/.ssh/`, never in the repo). First boot moves the key into place and deletes it from `/boot`.

On first boot cloud-init runs `roles/<role>.sh`:
- `kiosk`: labwc + Chromium `--kiosk $KIOSK_URL`, autologin, screen blanking off, `rpi-connect`
  (verify that screen sharing works on 2B under labwc; fall back to `rpi-connect-lite` for shell only).
- `server`: Syncthing (system service for the user), Tailscale from the official apt repo, unattended-upgrades.
- Both then run `bootstrap.sh pi-kiosk|pi-server` for the small user layer.

No custom Pi image build (pi-gen takes an hour, so it is too slow and heavy). Patching the official image's
boot files is reproducible enough and costs no CI time.

## Changes needed in myLinuxConfig

- `home/.chezmoi.toml.tmpl`: add `pi-kiosk` and `pi-server` to the `machine` choices, and default `mail`
  to false on Pis.
- `packages.yaml`: add an `apt:` section with layers (`pi-base`: git, fish, vim, ripgrep, fzf, bat, …)
  next to the Arch layers.
- `run_onchange_before_10-packages.sh.tmpl`: branch on `.chezmoi.osRelease.id` (arch → paru, raspbian/debian
  → `apt-get install`).
- `.chezmoiignore`: on Pis skip encrypted files (`.npmrc`, pip, oama), mail and Emacs so the Pis need **no
  GPG key**.
- Also add the `machine` lists there to bootstrap.sh's allowed values. Update the myLinuxConfig CLAUDE.md
  and README.

## GitHub/GitLab strategy

- **Personal = GitHub**, **work = GitLab** (stays as it is). Keep separate SSH keys per host in
  `~/.ssh/config` (`Host github.com` → `id_ed25519_personal`, `Host gitlab.<work>` → work key). Git identity
  is already split via `includeIf` on `~/projects/`. Manage the ssh config through chezmoi.
- Repos: `myLinuxSetup` (public), `myLinuxConfig` (private), Emacs config (private or public, your choice).
- Free tier fit: public repo → unlimited Actions. Release assets have no storage quota (GitLab free has
  400 CI min and a 10 GiB storage cap, which is why it isn't used here).
- CI (`ci.yml`): shellcheck + shfmt on all `*.sh`, `jq` validation of `archinstall.json`, a smoke test of
  `bootstrap.sh` in an `archlinux` container with `--dry-run`, the WSL build on tags → Release.
- Versioning: tag `vYYYY.MM.DD`. The Release is the "central point" where you download the WSL image. The
  README gives the one-liners for the laptop and Pi.
- Renovate/Dependabot (free) to bump the pinned RPi OS image and Actions versions.

## Extensibility

- **New software** → add it to a layer in myLinuxConfig `packages.yaml` (Arch or apt section). Nothing changes here.
- **New environment** (e.g. a VPS, a Pi 4 server with podman later) → add `envs/<x>/` if it needs a new
  provision method, plus `hosts/<name>.env`, plus a new `machine` value in chezmoi.
- **New system service** → a script in `envs/<env>/` or a role script. Rule: anything needing root or `/etc`
  goes here.

## Implementation order

1. Scaffold the repo: `lib/`, Makefile, README, **CLAUDE.md** (the /init deliverable: the layer boundary,
   make targets, how to test), `git init`, GitHub repo.
2. `bootstrap.sh` + `common.sh`, tested in an `archlinux` container against myLinuxConfig.
3. WSL env + CI release.
4. myLinuxConfig changes for the Pis (machine types, apt branch, ignores).
5. Pi env (flash.sh, user-data, kiosk/server roles).
6. Laptop env (archinstall.json + post-install.sh), tested in a QEMU/UEFI VM before real hardware. The
   detailed order (backup first, NAS before the wipe) is in `docs/laptop-concept.md`.
7. NAS runbook + compose, phone runbook.

## Verification

- `make lint` (shellcheck/shfmt) and CI green.
- WSL: `wsl --install --from-file build/arch-wsl.wsl --name arch-test`, then the OOBE runs the bootstrap and
  `chezmoi diff` is empty. Remove it afterwards with `wsl --unregister arch-test`.
- Laptop: in QEMU with OVMF, run archinstall with the config. Check that LUKS asks at boot, that
  `snapper list` shows pre/post snapshots after a pacman update, that a snapshot appears in the Limine
  menu, and that `systemctl hibernate` resumes. Hardware checks are in `docs/laptop-concept.md`.
- Pi: flash, boot, `ssh` in, `cloud-init status` reports done, kiosk shows the URL, Pi Connect is
  reachable, `tailscale status` and Syncthing UI work on the Pi 1.
- myLinuxConfig: `chezmoi execute-template --init --promptChoice "Machine type=pi-server" < home/.chezmoi.toml.tmpl`
  and render the packages script for each machine type.
