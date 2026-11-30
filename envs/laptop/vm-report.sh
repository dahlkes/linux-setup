#!/usr/bin/env bash
# Collect the state of a test install into one text file (read-only, changes nothing).
# Usage (in the VM or on the laptop, as your user): envs/laptop/vm-report.sh [label]
# Writes to /mnt/out (the VM's writable share = build/vm-out on the host) when mounted, else to ~.
# Asks for sudo once for the root-only parts (firewall, sbctl, btrfs).
set -uo pipefail

label=${1:-report}
out_dir=$HOME
if mountpoint -q /mnt/out 2>/dev/null; then out_dir=/mnt/out; fi
out=$out_dir/$(date +%Y%m%d-%H%M)-$label.txt
sudo -v || true

section() { printf '\n===== %s =====\n' "$*"; }
run() { # run <command...>: print the command and its output, never stop
  printf '$ %s\n' "$*"
  "$@" 2>&1 | head -n 200
}
has() { command -v "$1" >/dev/null 2>&1; }

{
  section "system"
  run uname -a
  run cat /proc/cmdline
  run hostnamectl --static
  run systemd-detect-virt
  run cat /etc/os-release

  section "boot"
  run cat /etc/default/limine
  run sh -c 'grep -H . /etc/limine-entry-tool.d/*.conf'
  run cat /etc/mkinitcpio.conf.d/10-myos.conf
  run sudo cat /etc/crypttab.initramfs
  run sudo find /boot -maxdepth 3 \( -name '*.efi' -o -name '*.EFI' -o -name 'limine.conf' -o -name 'vmlinuz-*' -o -name 'initramfs-*' \)
  run sudo grep -nE '^\s*(/|comment|protocol|path|image_path|cmdline|timeout|hash_mismatch)' /boot/limine.conf
  run ls /etc/pacman.d/hooks/
  if has sbctl; then
    run sudo sbctl status
    run sudo sbctl verify
  fi
  run sh -c 'ls /etc/myos/ 2>/dev/null'

  section "disk, swap, snapshots"
  run lsblk -f
  run findmnt -t btrfs,vfat,overlay,nfs4,autofs
  run swapon --show
  run cat /sys/power/mem_sleep
  run cat /sys/power/state
  if has snapper; then
    run sudo snapper -c root list
    run snapper -c home list
  fi
  if has btrfs; then run sudo btrfs device stats /; fi

  section "hibernate and resume"
  run sh -c 'cat /sys/power/resume /sys/power/resume_offset /sys/power/disk'
  run sh -c 'ls /sys/firmware/efi/efivars/ | grep -i hibernate || echo "no HibernateLocation variable (normal after a resume)"'
  run uptime
  run sh -c 'ls -l ~/hib.txt 2>&1'
  run journalctl --list-boots --no-pager
  # Previous boot: did the image get written? This boot: did the initramfs find and load it?
  run sh -c 'journalctl -b -1 -o short-monotonic --no-pager | grep -iE "PM: |hibernat|image|sleep" | tail -n 30'
  run sh -c 'journalctl -b 0 -o short-monotonic --no-pager | grep -iE "PM: |hibernat|resume|image" | head -n 40'
  run sh -c 'journalctl -b 0 -k --no-pager | grep -iE "virtio_gpu|drm|gpu" | tail -n 30'

  section "services"
  run systemctl --failed --no-pager
  run systemctl --user --failed --no-pager
  run systemctl --no-pager is-enabled greetd firewalld tailscaled snapper-timeline.timer limine-snapper-sync.service fstrim.timer
  run systemctl --user --no-pager is-active waybar swaync hypridle darkman os-wallpaper os-elephant os-walker os-osd emacs
  run journalctl -b -p err --no-pager -n 80

  section "network"
  run sudo firewall-cmd --get-default-zone
  run sudo firewall-cmd --get-active-zones
  run sudo firewall-cmd --zone=public --list-all
  run cat /etc/iwd/main.conf
  run ip -br link

  section "desktop"
  if has niri; then run niri validate; fi
  run ls -l /dev/dri
  run loginctl list-sessions --no-pager
  run journalctl -b -u greetd --no-pager -n 30
  run journalctl --user -b -u niri --no-pager -n 80
  # Session environment: niri-session imports the login shell's env into systemd --user, which can
  # override environment.d (PATH without ~/.local/bin breaks os-menu, os-theme, os-assistant, ...).
  run getent passwd "$USER"
  run sh -c 'grep -H . ~/.config/environment.d/*.conf'
  run sh -c 'systemctl --user show-environment | grep -E "^(PATH|LIBGL|WAYLAND|XDG_SESSION|XDG_CURRENT)"'
  run sh -c 'tr "\0" "\n" </proc/$(pidof -s niri)/environ | grep -E "^(PATH|LIBGL)"'
  run sh -c 'ls ~/.local/bin; ls -l ~/.bash_profile ~/.config/niri/local.kdl'
  # ghostty's own error output (works from a text console too, it attaches to the running niri).
  wl=$(find "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" -maxdepth 1 -name 'wayland-*' ! -name '*.lock' -printf '%f\n' 2>/dev/null | head -n1)
  if has ghostty && [ -n "$wl" ]; then
    run env WAYLAND_DISPLAY="$wl" LIBGL_ALWAYS_SOFTWARE=1 timeout 5 ghostty -e true
    run env WAYLAND_DISPLAY="$wl" timeout 5 ghostty -e true
  fi
  run sh -c 'cat ~/.local/state/os/theme/current'
  run sh -c 'ls -la ~/.local/state/os/ ~/.local/state/os/theme/'
  if has os-doctor; then run os-doctor; fi
  if has chezmoi; then run chezmoi status --exclude=encrypted; fi
  run journalctl --user -b --no-pager -p warning -n 80
} >"$out" 2>&1

echo "report written to $out"
