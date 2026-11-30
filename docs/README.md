# Documentation

| Document | What it covers |
|---|---|
| [`roadmap.md`](roadmap.md) | The overall design: layers 0–2, repo layout, how each environment is provisioned, GitHub strategy, implementation order. |
| [`laptop-concept.md`](laptop-concept.md) | The full design for the `laptop` environment: Arch + niri on a Framework 13 (11th Gen), including NAS, phone and coding-agent integration. |
| [`../envs/laptop/README.md`](../envs/laptop/README.md) | Runbook for the laptop: install from the ISO, post-install steps, VM testing, recovery. |
| [`vm-test.md`](vm-test.md) | Step-by-step VM test of Phases 1–3 with checkboxes, incl. Secure Boot and a report script. |
| `phone.md` *(planned)* | Checklisted runbook for pairing the phone (KDE Connect, Quick Share, scrcpy, DAVx5, Tailscale). |
| `../envs/nas/README.md` *(planned)* | Runbook for the Synology baseline and the compose files. |

The repo-level [`README.md`](../README.md) has the quick start, and [`CLAUDE.md`](../CLAUDE.md) has the
rules for working on the repo with a coding agent.

## How the pieces fit

```
Arch ISO / WSL / SD card
  └─ layer 0–1 (this repo): disk, LUKS, bootloader, /etc, system services
       └─ lib/bootstrap.sh <machine>
            └─ layer 2 (myLinuxConfig, private): packages, dotfiles, user services, secrets
```

Everything that needs root or `/etc` lives here. Software is only ever added in myLinuxConfig
`packages.yaml`. This repo is public: no secrets, tokens, keys or passwords, and no private hostnames
or email addresses in docs.

## Progress

### Foundation

- [x] Repo scaffold: `lib/common.sh`, `lib/bootstrap.sh`, Makefile (`lint`, `test-bootstrap`), host files
      for both Pis
- [x] `bootstrap.sh` dry-run passes for `wsl`, `laptop`, `pi-kiosk`, `pi-server`
- [x] CI (`.github/workflows/ci.yml`): `make test` (shellcheck, shfmt, archinstall.json, bootstrap
      dry-run) + `make secrets` (gitleaks) in an `archlinux` container, green on GitHub.
- [ ] WSL image build + release
- [ ] Pi flash + cloud-init roles

### Laptop feature (see `laptop-concept.md`)

- [x] Concept written and approved; roadmap switched from GRUB to Limine and extended with NAS and phone
- [x] Phase 0 – backup of the old install to an external disk *(manual, on the laptop)*
- [x] Phase 1 – written: `install.sh` + archinstall template and renderer, `post-install.sh` with 12
      steps, `hosts/framework13.env`, `make test-laptop`, `make vm`. Passes `make test` (lint, dry-run
      rendering for 512n and 4Kn disks).
- [x] Phase 1 – tested in the QEMU/OVMF VM (2026-11-19, `vm-test.md`): install, LUKS prompt behind
      Plymouth, our Limine menu, snapshot boot, Secure Boot incl. the tampered-config check.
      Hibernate writes the image and the resume restores it, then the VM resets (no kernel message;
      likely the nested KVM under WSL2/Hyper-V, `VM_KVM=0` would tell) → verify on the laptop.
- [x] Phase 1 – installed on the Framework (2026-11, without NAS). Confirmed on the hardware:
      hibernate/resume, fingerprint unlock on the lock screen (faillock no longer counts fingerprint
      unlocks), Framework keys for sound/brightness/Print, Wi-Fi MAC random per network and stable on
      return, nmap from the LAN finds every TCP port and the KDE Connect/Syncthing UDP ports filtered
      in the `public` zone. 689 Emacs tests pass on the laptop.
- [ ] Phase 1 – still open on the Framework: sleep drain overnight, remaining Framework keys, scan in
      the `home` zone (only KDE Connect + Syncthing), Secure Boot (`post-install.sh secureboot`, BIOS
      in Setup Mode)
- [x] Phase 2 – written in myLinuxConfig: package layers, `os-theme` (4 families × light/dark),
      niri/waybar/walker/swaync/swayosd/hyprlock/hypridle/ghostty configs, `os-*` commands (menu,
      capture, phone, assistant, status panels, doctor, update). Rendering and shellcheck pass.
- [x] Phase 2 – checked in the VM: `niri validate`, services, keys, theme switch both ways, org
      capture, `os-doctor`. (`Print` is taken by Windows in the VM.)
- [ ] Phase 2 – still open: `os-workspace` (project sessions), webapps, battery-limit toggle,
      restic/vdirsyncer timers (with Phase 4), Emacs daemon + org clock export (with Phase 3)
- [x] Phase 3 – Emacs config runs in WSL and on native Linux (`my/wsl-p`): D-Bus notifications,
      `xdg-open`, theme synced both ways with `os-theme`, capture frame for Super+C, org clock in the
      bar; palettes aligned with the Emacs theme variants; `emacs-wayland` as a user service on the
      laptop, org-protocol handler. 685 Emacs tests pass (14 new).
- [ ] Phase 3 – still open: agent in the editor (claude-code-ide.el or agent-shell; needs a new
      pinned package in the straight lockfile)
- [ ] Phase 4 – NAS runbook + compose (rest-server, Syncthing hub, ntfy)
- [ ] Phase 5 – phone runbook
- [ ] Phase 6 – coding agent as system assistant
- [ ] Phase 7 – UX integrity review on hardware

**Review (2026-11-17):** three independent reviews of all three repos found 43 issues (among them
Secure Boot without config enrolment, a boot-switch order that could leave the laptop unbootable,
the power key suspending instead of opening the menu, the theme not switching at sunset, and the
capture frame losing refiles). All are fixed; `make test`, shellcheck and the 689 Emacs tests pass.

**VM test (2026-11-19)** found and fixed: `~/.local/bin` missing from the session PATH (niri-session
imports the login shell's environment over environment.d; fish is now the login shell, and
`~/.bash_profile` sets it too), LTS booting by default (`BOOT_ORDER`), and a Secure Boot check that
never fired (`sbctl verify | grep -q` under pipefail). Snapshots taken before Secure Boot keep
unsigned kernel images and don't boot with it on; the step now makes a signed snapshot right away.

**Next step:** finish the open Phase 1 checks on the Framework (sleep drain, Secure Boot), then the
open Phase 2/3 items.
