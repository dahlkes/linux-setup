# Laptop concept: Arch + niri on the Framework 13 (11th Gen)

The design for the `laptop` environment: a calm, consistent, good-looking personal OS on niri. It
must be stable on the Framework, with suspend and hibernate working, and secure by default. The NAS, the
phone and a coding agent are built in as core parts, not add-ons. Omarchy is the reference for the look
and for its menu and info-panel concepts. We copy concepts, not code.

This repo owns layers 0–1 (see `roadmap.md`). The desktop, packages and agent config live in the
private myLinuxConfig repo, and the editor parts live in the Emacs config. This document describes all
of them so the whole system can be read in one place.

## Decisions

- **Disk:** one LUKS2 container with btrfs subvolumes, not a separate `/home` partition.
- **Shell:** Omarchy-style composable parts on niri, themed by our own theme engine.
- **Unlock:** LUKS passphrase at a themed Plymouth prompt, then autologin.
- **Bootloader:** Limine instead of GRUB (see Phase 1).
- **NAS:** backup target, sync hub, network shares, calendar/contacts/photos, and self-hosted apps.

## Design principles

These are the review criteria for every phase.

1. **One system, not a collection of parts.** One palette, one font pair, one corner radius, one gap
   size and one animation curve on every surface: boot, lock screen, bar, menus, terminal, editor and
   GTK/Qt.
2. **Everything reachable in at most two keystrokes, and every menu discoverable.** `Super` is the OS
   layer, with mnemonic bindings and a built-in cheatsheet.
3. **Every change is reversible.** Snapper before every package transaction, bootable snapshots, all
   config in git, and agent changes always go through git.
4. **Declarative and reproducible.** Wiping the laptop and running two commands brings it back.
5. **Secure by default, convenient by design.** No listening services on foreign networks, secrets
   never in the public repo, and the agent never has passwordless root.

## Responsibility map

| Concern | Where |
|---|---|
| Disk, LUKS, Limine, Plymouth, Secure Boot, swap/hibernate, sleep policy, greetd autologin, firewalld, Tailscale, NFS automounts, v4l2loopback/udev, maintenance timers | **myLinuxSetup** `envs/laptop/` + `hosts/<laptop>.env` |
| Packages (layers), niri/waybar/walker/…, theme engine, `os-*` scripts, user services, restic, vdirsyncer, `~/.claude/` (agent config) | **myLinuxConfig** |
| Linux adaptations, theme sync, capture, agent integration in the editor | **Emacs config** |
| DSM baseline, shares, NFS rules, Syncthing hub, rest-server, ntfy, self-hosted apps as compose files (no secrets) | **myLinuxSetup** `envs/nas/` (runbook + compose) |
| Phone setup (apps, pairing) | runbook `docs/phone.md` (manual, checklisted) |

---

## Phase 0 – Preparation (on the current install)

1. **Back up the current laptop before anything is wiped:** `/home`, `~/.ssh`, `~/.gnupg`, and an
   offline export of the GPG key. The NAS is not set up yet, so this goes to an external disk.
2. Update the firmware with `fwupdmgr`: the latest 11th-Gen BIOS (3.x) and the **Goodix fingerprint
   firmware**. 11th Gen needs this update before fprintd works.
3. In the BIOS: set a supervisor password and a battery charge limit (80%). Put Secure Boot into
   *Setup Mode* (erase keys) right before the `40-secureboot` step.
4. Write down the RAM size, which sets the swap size for hibernate.

## Phase 1 – Provisioning (layers 0–1, this repo)

### Disk layout (`envs/laptop/archinstall.json`)

```
nvme0n1p1  ESP   2 GiB   FAT32  /boot      (Limine, kernels, initramfs, snapshot kernels)
nvme0n1p2  LUKS2 rest    argon2id (cryptsetup default), opened as "root"
  └─ btrfs (compress=zstd:1, noatime, discard=async)
     @            /
     @home        /home
     @snapshots   /.snapshots
     @home_snaps  /home/.snapshots
     @var_log     /var/log
     @pkg         /var/cache/pacman/pkg
     @swap        /swap        (nodatacow, swapfile = RAM + 1 GiB, hibernate only)
zram (zstd, ram/2, prio 100) for normal swapping
```

- archinstall sets: Limine with Plymouth, `linux` + `linux-lts` (LTS as a fallback boot entry),
  `intel-ucode`, NetworkManager with the iwd backend, pipewire, bluetooth, power-profiles-daemon, zram.
- **`install.sh` instead of `archinstall --config-url`:** archinstall needs exact partition sizes for
  the real disk and silently installs *without* LUKS when the config has no encryption password. So
  `install.sh` runs on the ISO, measures the disk, asks for the passphrases (RAM only, shredded
  afterwards), renders the config from the `archinstall.json` template and checks it with the same
  rules archinstall applies (`make test-laptop` does that for a 512n and a 4Kn disk).
- **Limine instead of GRUB**, the same as Omarchy: bootable snapshots (`limine-snapper-sync`), a
  themable menu, and clean Secure Boot. GRUB's LUKS2 and Secure Boot story is worse.
- **Console keymap `us`** although the keyboard is US International: dead keys at the LUKS prompt
  make passphrases with `' " ` ~ ^` hard to type. The desktop uses `us(intl)`.

### `envs/laptop/post-install.sh` → idempotent steps `envs/laptop/steps/NN-*.sh`

Each step can be run on its own (`post-install.sh [step…]`); the runbook
[`envs/laptop/README.md`](../envs/laptop/README.md) lists them all. The design decisions:

- **systemd initramfs** (`10-boot`). archinstall builds the busybox one (`encrypt` hook) unless a
  FIDO2 key is used. The systemd one is needed for the themed Plymouth LUKS prompt and for resuming
  from the btrfs swapfile via the HibernateLocation EFI variable (no `resume_offset`). The LUKS volume
  is described in `/etc/crypttab.initramfs`, not on the cmdline, so archinstall's original entries
  still boot if the switch ever fails halfway.
- **UKIs built by `limine-mkinitcpio-hook`** (AUR). Kernel parameters are limine-entry-tool drop-ins,
  one per step (`/etc/limine-entry-tool.d/myos-<step>.conf`), rebuilt once per run. Once the managed
  setup boots, archinstall's own Limine files (its config next to the fallback binary, the plain
  kernels, its pacman hook) are removed, so nothing stale can be booted after a BIOS update.
  `sd-btrfs-overlayfs` makes booted snapshots writable.
- **Snapper on the flat layout** (`15-snapper`): root only pre/post via snap-pac, home hourly for 7
  days. Restoring goes through `limine-snapper-restore`; `snapper rollback` doesn't fit because the
  cmdline mounts `subvol=/@` explicitly.
- **Hibernate** (`20-hibernate`): swapfile = RAM + 1 GiB at the lowest priority behind zram; lid →
  suspend-then-hibernate after 90 min. **No kernel lockdown**, because it would block hibernate.
- **Secure Boot** (`40-secureboot`, manual): own keys plus Microsoft's (option ROMs). Limine treats
  Secure Boot as inactive unless a config checksum is enrolled, and with sbctl + snapper the UKIs
  carry no cmdline of their own (snapshots need theirs). So the checksum of `limine.conf` is enrolled
  into the signed Limine binary, and limine-update / limine-snapper-sync re-enroll and re-sign after
  every change (`ENABLE_ENROLL_LIMINE_CONFIG=yes`). The fallback binary is off: it would be replaced
  by an unsigned copy on every update. *(An earlier version skipped the enrolment; the review of
  2026-11-17 found that this left the cmdline unprotected.)*
- **Network** (`50-network-security`): public zone is the default and closed (only DHCPv6); home and
  tailnet zones allow KDE Connect + Syncthing. A random MAC per network (iwd), no sshd, mild sysctl
  hardening, persistent journal.
- **Session** (`60-session`): greetd autologin into niri after the LUKS prompt, tuigreet as fallback.
  Autologin gives PAM no password, so gnome-keyring can't unlock itself: the keyring holds only
  low-value secrets and gets an empty password, which is acceptable because the disk is
  LUKS-encrypted (same as Omarchy). High-value secrets stay in GPG and the password manager.
- **NAS** (`70-nas`): NFSv4.1 automounts over Tailscale (`hard`, the shares are writable), no credentials; the NAS exports only to the
  laptop's Tailscale IP.

The order on a fresh install: `post-install.sh` → `lib/bootstrap.sh laptop` (niri comes from
myLinuxConfig) → `post-install.sh session framework` (autologin, hyprlock PAM) → optionally `post-install.sh secureboot`.

**Also in this repo:** the host file `hosts/framework13.env`, `make test-laptop`, and `make vm`
(QEMU + OVMF, repo shared into the VM). `make secrets` (gitleaks) runs in CI; still open: a pre-commit hook
for local scans before pushing.

## Phase 2 – The desktop (myLinuxConfig)

### Package layers (`packages.yaml`)

The Hyprland-only `desktop` layer is replaced by:

- `wayland`: pipewire stack, xdg-desktop-portal-gnome + gtk, gnome-keyring, polkit-gnome, wl-clipboard,
  cliphist, grim, slurp, satty, wf-recorder, brightnessctl, playerctl, wlsunset
- `niri`: niri, xwayland-satellite, waybar, walker + elephant, swaync, swayosd, hyprlock, hypridle,
  swaybg/awww, ghostty, impala, bluetui, wiremix, btop, fastfetch
- `look`: adw-gtk3, qt6ct/kvantum, Papirus icons, a cursor theme, Inter + CaskaydiaCove Nerd Font
- `phone`: kdeconnect, scrcpy, android-tools, rquickshare (AUR), v4l2loopback-dkms
- `nas`: nfs-utils, restic, vdirsyncer, khal, khard
- `assistant`: Claude Code (official native installer in a `run_once` script, because it auto-updates),
  nodejs (MCP), `gh`

The packages script selects these layers for `laptop`. The services script enables the user services:
kdeconnectd, swaync, hypridle, restic timer, vdirsyncer timer, Emacs daemon, cliphist.

**As implemented** (myLinuxConfig):
- Clipboard history comes from walker's elephant clipboard provider, so cliphist is dropped.
- kvantum is dropped: qt6ct with a rendered palette is enough.
- `android-tools`, `v4l2loopback` and `nfs-utils` are system packages from envs/laptop.
- Services: waybar, swaync, hypridle, darkman and the wallpaper are systemd user units bound to
  `graphical-session.target`. elephant, walker, swayosd, the polkit agent and kdeconnectd start from
  niri's `spawn-at-startup`, so they get the session environment.
- The restic and vdirsyncer timers come with Phase 4, and the Emacs daemon with Phase 3.
- The theme engine's palette files are plain `key=#hex` lines rather than TOML, so `os-theme` stays a
  dependency-free bash script.

### Theme engine ("one palette, every surface")

- `~/.config/os/themes/<name>/{palette.toml, wallpapers/}`. The initial themes are the four families the
  editor already uses: **flexoki, nord, everforest, catppuccin**, each with light and dark variants.
- `os-theme set <name> [light|dark]` renders small **color include files** into
  `~/.local/state/os/theme/`. The chezmoi-managed configs only *include* them, so `chezmoi diff` stays
  clean. Targets:
  - niri (`include`, needs niri ≥ 25.11; otherwise render the whole config), waybar `@import`, walker,
    swaync, swayosd, hyprlock
  - ghostty, btop, fzf/bat/starship, GTK 3/4 (`gtk.css` accent), qt6ct palette
  - wallpaper
  - Emacs via `emacsclient --eval '(my/theme-apply "flexoki" (quote dark))'`
- Light/dark goes through the portal (`gsettings … color-scheme`), so Firefox, GTK and Emacs follow it.
  **darkman** switches at sunrise and sunset, with a manual toggle in the menu.
- **Design tokens** (fixed, theme-independent): radius 10, gaps 8/16, border 2, Inter 11/13, mono
  CaskaydiaCove, one niri animation curve, blur and opacity only for overlays.

### Interaction model (keyboard first)

| Key | Function |
|---|---|
| `Super+Space` | walker: apps, windows, calculator, emoji, files, notes search, web, `?` = ask the agent |
| `Super+Alt+Space` | **os-menu** (walker dmenu tree): Apps · Capture · Phone · NAS · Style · Toggle · Update · Snapshots · Setup · System · About |
| `Super+A` | **Assistant**: floating dropdown terminal with Claude Code |
| `Super+Return / E / B` | terminal / `emacsclient -c` / browser |
| `Super+C` | global org-capture (small emacsclient frame, closes when done) |
| `Super+P` / `Super+Shift+P` | phone window (scrcpy) / send a file via Quick Share or KDE Connect |
| `Super+V` / `Super+.` | clipboard history (synced with the phone) / emoji |
| `Print` / `Super+Print` / `Super+Shift+T` | region screenshot → satty / record screen / OCR region → clipboard |
| `Super+N` | notification center (phone notifications included) |
| `Super+O` / `Super+Tab` | niri overview |
| `Super+Esc` | power menu (lock, suspend, hibernate, reboot, firmware setup) |
| `Super+Shift+/` | keybinding cheatsheet (niri hotkey overlay) |

### Info panels (waybar)

- Left: named niri workspaces (`web`, `code`, `org`, `chat`, …).
- Center: clock; the tooltip shows the calendar and the next appointments from the NAS calendar.
- Right, in order:
  - Org clock: the task currently clocked into.
  - Agent status: idle / working / waiting for you.
  - Phone: battery and unread notifications.
  - NAS: reachable or not, and the age of the last backup (amber > 2 days, red > 7).
  - Updates and an Arch News flag.
  - Network, Bluetooth, audio, battery and power profile.

Clicks open TUIs as floating windows (impala, bluetui, wiremix, btop), the same pattern Omarchy uses.

### Quality of life

- **Snapshots as undo:** `os-menu → Snapshots` lists snapper snapshots with a diff. Restore a single
  file, or boot an older snapshot from Limine.
- **Update ritual:** `os-update` shows the Arch News since the last update, runs `paru -Syu`
  (snap-pac takes the snapshot), the pacnew/pacdiff check, flatpak and fwupd, then prints a short
  report. On request the agent summarizes the news and the risks.
- **Health:** `os-doctor` checks failed units, journal errors since boot, btrfs device stats and
  scrub, NVMe SMART, free space, backup age and snapshot count. Waybar warns when something is wrong.
- **Focus mode:** DND + hidden bar + org clock-in in one toggle.
- **Project sessions:** `os-workspace <project>` opens editor, terminal and browser in a named
  workspace.
- Night light (wlsunset).
- Idle sequence on battery: dim at 2.5 min, lock at 5 min, display off at 5.5 min, suspend at 15 min.
  On AC: lock only.
- Webapps as app windows with their own icons.
- Battery charge limit toggle.
- The lock screen uses fingerprint + password and the same wallpaper and palette as the bar.

### Applications

Layers `apps-web`, `office`, `media` and `tools` in myLinuxConfig `packages.yaml`; default apps are
set by its `run_onchange_after_25-default-apps.sh.tmpl`. Printing is step `65-printing` here.

- **Browser:** Zen daily (the default, `Super+B`); Chromium as fallback for sites that break and for
  Teams as an installed web app.
- **Passwords:** Bitwarden desktop + browser extension + `rbw` for scripts and Emacs, against
  Vaultwarden on the NAS.
- **Office:** OnlyOffice for MS formats (most documents are docx/xlsx/pptx). LibreOffice for odt and
  `soffice --headless --convert-to pdf`. Carlito/Caladea/Liberation keep docx layouts intact.
- **PDF:** Okular reads, annotates and fills forms; PDF Arranger/qpdf for pages; img2pdf,
  ghostscript, pandoc and ocrmypdf convert and OCR.
- **Signing:** a visual signature is a transparent PNG placed with Xournal++ or Okular; the image
  stays out of this public repo. Certificate signatures (PAdES) come from Okular: import the
  certificate once with `pk12util -i cert.p12 -d sql:$HOME/.pki/nssdb`, then select that NSS
  directory under Okular → Settings → Digital signatures. Qualified signatures are out of scope.
- **Typesetting:** Typst (+ tinymist LSP) instead of LaTeX.
- **Meetings:** Webex native client (screen sharing through the portal); Teams as a Chromium web app.
- **Media/tools:** mpv, Loupe, GIMP, Inkscape; File Roller; draw.io, D2 (Mermaid on demand via
  `npx`), Excalidraw in the browser; RustDesk for remote support.
- **Printer:** HP via CUPS + hplip; driverless discovery through Avahi (browse-only) on home and
  tailnet.

## Phase 3 – Editor (Emacs config)

- Theme: replace the Windows registry polling with a D-Bus listener on
  `org.freedesktop.appearance color-scheme`, and add `my/theme-apply` as the API for `os-theme`.
- Notifications via `notifications-notify`, URLs via `browse-url`, files via `xdg-open` instead of the
  WSL helpers.
- pgtk Emacs with pixel-scroll interpolation, pinentry-gnome3, Emacs as a systemd user daemon,
  org-protocol and a dedicated capture frame for `Super+C`.
- Export the org clock to a waybar status file (`org-clock-in/out` hooks).
- Agent in the editor: **claude-code-ide.el** (MCP bridge, so the agent sees buffers and diagnostics) or
  **agent-shell** (ACP, agent-agnostic), plus gptel for quick inline prompts.
- Syncthing paths stay as they are; the NAS becomes the always-on peer.

## Phase 4 – Synology NAS (`envs/nas/`, runbook + compose, no secrets)

- **Baseline:**
  - DSM auto-updates for security fixes, 2FA, admin account disabled, firewall on.
  - Tailscale as the only remote access. No port forwarding and no QuickConnect.
  - Btrfs volumes with **immutable snapshots** (Snapshot Replication).
  - Hyper Backup offsite (USB or cloud) for 3-2-1.
- **Shares/NFS:** NFS rules only for the laptop's Tailscale IP, squash "map all users" to the owner.
- **Backup:** `restic/rest-server` in Container Manager with `--append-only --private-repos`. The laptop
  runs restic as a user timer over `/home` minus caches, plus a monthly `restic check` and a restore-test
  reminder. Ransomware or a faulty agent can't delete backups.
- **Syncthing hub:** the NAS is the always-on peer for the synced folders (notes, handwriting, shared
  folders, phone camera as receive-only). The Pi 1 keeps only Tailscale and spare roles.
- **Calendar/contacts:** Synology Calendar/Contacts (CalDAV/CardDAV). Laptop: vdirsyncer → khal/khard.
  Phone: DAVx5.
- **Photos:** Synology Photos on the phone for backup; the laptop uses the `/mnt/nas/photo` share.
- **Self-hosted apps:** compose files in `envs/nas/apps/<app>/`, reachable only on the tailnet
  (`tailscale serve` or a reverse proxy with a certificate). The first app is **ntfy**, the push channel
  for backups, the agent and `os-doctor`. Later candidates: Vaultwarden, Paperless-ngx, Immich
  (depending on the NAS model and RAM).

## Phase 5 – Phone ("Continuity" for Android, `docs/phone.md`)

| iPhone/Mac feature | Our equivalent |
|---|---|
| Notifications/SMS on the Mac | **KDE Connect**: notifications with replies, SMS, calls, media control, ring phone, battery |
| Universal Clipboard | KDE Connect clipboard sync + cliphist |
| AirDrop | **rquickshare** (Quick Share protocol, works with Samsung Quick Share) + KDE Connect share |
| iPhone Mirroring | **scrcpy** over wireless debugging (also over Tailscale): `Super+P` opens the phone as a window; `--new-display` runs phone apps as separate windows |
| Continuity Camera | `scrcpy --video-source=camera` → v4l2loopback webcam, plus the phone mic |
| Instant Hotspot | NM profile for the phone hotspot with lower priority, auto-connects when no Wi-Fi is available |
| iCloud | NAS: Syncthing, Synology Photos, DAVx5 calendar/contacts |
| Phone as remote | KDE Connect remote input/presenter and run commands (lock, media, "ask the agent") |
| Handoff for the agent | Claude Code Remote Control from the phone app, plus ntfy pushes for "agent needs approval" |

Everything also works away from home because Tailscale runs on the phone, laptop and NAS. Samsung DeX
and Link to Windows don't exist for Linux; this table is the honest replacement.

## Phase 6 – Coding agent as "system assistant" (myLinuxConfig, `~/.claude/`)

- **Knowledge:** a global `~/.claude/CLAUDE.md` (plus an `AGENTS.md` symlink so it stays
  agent-agnostic) holds the machine map: repos and layer rules, packages only via `packages.yaml`,
  `chezmoi diff` before `apply`, NAS/phone/backup topology and the `os-*` commands.
- **Skills:** `add-software` (packages.yaml → diff → apply → commit), `system-update`, `diagnose`
  (journal, coredumps, `os-doctor`), `snapshot-restore`, `nas`, `backup-status`, `phone`, `theme`,
  `new-host`.
- **Interfaces:** `Super+A` dropdown, the walker `?` prefix (`claude -p`), the editor, and Remote
  Control from the phone.
- **Proactive:** a weekly user timer runs `claude -p` with read-only permissions: `os-doctor`, Arch
  News, backup age. It writes a report and TODOs into the org inbox, which shows up in the agenda and on
  the phone.
- **Guardrails:**
  - `settings.json` allows read-only system commands (journalctl, systemctl status, snapper list,
    pacman -Q, chezmoi diff). File edits and applies need approval.
  - Deny reading `~/.ssh/**` and `~/.gnupg/**`, decrypting `*.asc`, and `chezmoi cat` on encrypted files.
  - Bash runs in the Claude Code sandbox (bubblewrap).
  - **No NOPASSWD sudo.** Root actions run in the user's own terminal and are backed by snap-pac.
  - A PreToolUse hook blocks `dd`, `mkfs`, `wipefs`, `rm -rf /`, `cryptsetup` and `sbctl` key
    operations.
  - Every change goes through git, so it is reviewable and revertible.
- **Hooks → UX:** a Notification/Stop hook updates the waybar state, sends `notify-send`, and pushes
  via ntfy when the laptop is locked.

## Phase 7 – UX integrity review

A checklist on real hardware:

- The same radius, gaps, palette and fonts on every surface (Plymouth → Limine → hyprlock → bar →
  walker → swaync → GTK/Qt app → editor → terminal).
- A theme switch reaches every surface in under 1 s with no restart.
- Every function can be found via `os-menu` and the cheatsheet.
- No orphaned or unthemed dialogs: polkit, file picker, pinentry.

---

## Implementation order

1. This document, plus the `roadmap.md` update.
2. Phase 0 (backup!) in parallel with Phases 1 and 2 **in a QEMU/OVMF VM**, including a niri session
   with virtio-gpu.
3. Install on hardware: Phase 1 → `40-secureboot` → `bootstrap.sh laptop`. Without the NAS:
   `NAS_HOST` stays empty, `70-nas` skips itself, the bar and menu hide the NAS, and Phase 0's backup
   is on an external disk.
4. Phase 4: NAS baseline, rest-server and Syncthing hub; then set `NAS_HOST` and rerun `70-nas`.
5. Phase 3 editor, Phase 5 phone, Phase 6 assistant, Phase 7 review.

## Verification

- **CI/local:** `make lint`, `make test-bootstrap`, `jq` on `archinstall.json`, gitleaks. In
  myLinuxConfig: `chezmoi execute-template` for `machine=laptop` plus rendering the packages script.
- **VM:**
  - archinstall with the config; LUKS asks at boot behind Plymouth.
  - `snapper list` shows pre/post after `pacman -S`, and a snapshot boots from the Limine menu.
  - `systemctl hibernate` resumes correctly.
  - niri starts via greetd autologin; `os-theme set nord light` changes every surface; `chezmoi diff`
    is empty.
- **Hardware:**
  - `sbctl status` reports Secure Boot enabled.
  - Suspend drain measured over 8 h (target < 1 %/h; pick s2idle or deep). Lid →
    suspend-then-hibernate → resume after 90 min with the LUKS prompt.
  - Fingerprint works at the lock screen.
  - `firewall-cmd --get-active-zones` shows `public` on foreign Wi-Fi; an outside nmap scan finds no
    open ports.
- **NAS/phone:**
  - `/mnt/nas/*` mounts on access at home and over LTE tethering.
  - `restic snapshots` is current; a delete attempt from the laptop fails (append-only); a test restore
    works.
  - KDE Connect notification, clipboard and file transfer work both ways. Quick Share works from the
    phone. `Super+P` shows the phone. The phone camera works as a webcam in the browser.
  - An appointment created on the phone shows up in waybar.
- **Agent:**
  - "Install package X" ends as a commit in myLinuxConfig plus an applied state.
  - Reading `~/.ssh` is denied.
  - The weekly report shows up in the org inbox.
  - The hook updates the waybar status and sends an ntfy push.

## Open items

- NAS model, CPU architecture, RAM (container capacity, Immich yes/no) and DSM version.
- Vaultwarden on the NAS for the Bitwarden clients (depends on the NAS model and container
  capacity above; until then the Bitwarden cloud).
- Drop `-git` AUR packages from the mail layer where possible (stability).
