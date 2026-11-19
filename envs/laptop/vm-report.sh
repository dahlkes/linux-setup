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
  if has sbctl; then run sudo sbctl status; run sudo sbctl verify; fi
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
  run sh -c 'cat ~/.local/state/os/theme/current'
  run sh -c 'ls -la ~/.local/state/os/ ~/.local/state/os/theme/'
  if has os-doctor; then run os-doctor; fi
  if has chezmoi; then run chezmoi status --exclude=encrypted; fi
  run journalctl --user -b --no-pager -p warning -n 80
} >"$out" 2>&1

echo "report written to $out"
