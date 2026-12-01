#!/usr/bin/env bash
# Install Arch on the laptop from the Arch ISO: LUKS2 + btrfs subvolumes + Limine.
#
# Usage (on the ISO, as root, from a clone of this repo):
#   envs/laptop/install.sh [--dry-run] [--silent] [--disk /dev/nvme0n1] <host>
#
# Asks for the LUKS passphrase and the user password, renders the archinstall config for the chosen
# disk and runs archinstall. Credentials only ever live in RAM (/tmp on the ISO) and are shredded on
# exit. --silent skips archinstall's review menu. --dry-run renders the config for a fake 512 GB disk
# (override with DISK_BYTES / SECTOR_SIZE) and prints it, without touching anything.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$here/../../lib/common.sh"

dry_run=false
silent=false
disk=
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) dry_run=true ;;
    --silent) silent=true ;;
    --disk)
      disk=${2:?--disk needs a device}
      shift
      ;;
    -h | --help)
      sed -n '2,11s/^# \{0,1\}//p' "$0"
      exit 0
      ;;
    -*) die "unknown option: $1" ;;
    *) break ;;
  esac
  shift
done
[ $# -eq 1 ] || die "usage: $0 [--dry-run] [--silent] [--disk DEV] <host>"
load_host "$1"
[ "$ENV" = laptop ] || die "hosts/$1.env is ENV=$ENV, not laptop"
: "${USERNAME:?USERNAME missing in host file}"

# Turn the clone's origin into an https URL the new system can clone without an SSH key.
repo_url() {
  local url
  url=$(git -C "$here" remote get-url origin 2>/dev/null) || return 0
  case $url in
    git@github.com:*) url="https://github.com/${url#git@github.com:}" ;;
    https://*) ;;
    *) url= ;;
  esac
  printf '%s' "$url"
}

pick_disk() {
  local disks
  mapfile -t disks < <(lsblk -dpno NAME,TYPE,RO,RM | awk '$2 == "disk" && $3 == 0 && $4 == 0 {print $1}')
  [ ${#disks[@]} -gt 0 ] || die "no writable internal disk found"
  if [ ${#disks[@]} -eq 1 ]; then
    disk=${disks[0]}
    return
  fi
  lsblk -dpo NAME,SIZE,MODEL "${disks[@]}" >&2
  PS3="Install to which disk? "
  select disk in "${disks[@]}"; do [ -n "$disk" ] && break; done
}

read_secret() { # <prompt> <var>
  local a b
  while :; do
    # End of input (Ctrl-D, closed stdin) would otherwise loop here forever.
    read -rsp "$1: " a || die "no input"
    echo >&2
    read -rsp "$1 (again): " b || die "no input"
    echo >&2
    [ "$a" = "$b" ] || {
      warn "entries differ, try again"
      continue
    }
    [ ${#a} -ge 8 ] || {
      warn "use at least 8 characters"
      continue
    }
    printf -v "$2" '%s' "$a"
    return
  done
}

workdir=$(mktemp -d /tmp/laptop-install.XXXXXX)
cleanup() {
  [ -f "$workdir/user_credentials.json" ] && shred -u "$workdir/user_credentials.json"
  rm -rf "$workdir"
}
trap cleanup EXIT

render_args=(
  --template "$here/archinstall.json" --out-dir "$workdir"
  --esp-gib "${ESP_SIZE_GIB:-2}" --hostname "$HOST" --username "$USERNAME"
  --timezone "${TIMEZONE:-UTC}" --lang "${LANG_SYSTEM:-en_US.UTF-8}" --keymap "${KEYMAP:-us}"
  --repo-url "$(repo_url)"
)

if $dry_run; then
  python3 -I "$here/render-config.py" "${render_args[@]}" --no-creds \
    --disk "${disk:-/dev/nvme0n1}" --disk-bytes "${DISK_BYTES:-512110190592}" --sector-size "${SECTOR_SIZE:-512}"
  cat "$workdir/user_configuration.json"
  exit 0
fi

require_root
require_cmd archinstall python3 lsblk blockdev shred
[ -d /sys/firmware/efi/efivars ] || die "not booted in UEFI mode"
loadkeys "${KEYMAP:-us}" # type the passphrases with the same layout the LUKS prompt will use

[ -n "$disk" ] || pick_disk
[ -b "$disk" ] || die "not a block device: $disk"
lsblk -po NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$disk" >&2
warn "ALL DATA ON $disk WILL BE ERASED."
read -rp "Type the disk name ($disk) to continue: " answer
[ "$answer" = "$disk" ] || die "aborted"

read_secret "LUKS passphrase" LUKS_PASSWORD
read_secret "Password for $USERNAME" USER_PASSWORD
export LUKS_PASSWORD USER_PASSWORD

# umask only for the credentials file: archinstall must not inherit it, or /etc/passwd, /home and
# everything else it creates on the new system end up readable by root only.
(
  umask 077
  python3 -I "$here/render-config.py" "${render_args[@]}" \
    --disk "$disk" --disk-bytes "$(blockdev --getsize64 "$disk")" --sector-size "$(blockdev --getss "$disk")"
)
unset LUKS_PASSWORD USER_PASSWORD

args=(--config "$workdir/user_configuration.json" --creds "$workdir/user_credentials.json")
$silent && args+=(--silent)
archinstall "${args[@]}"

log "installed. Reboot, log in as $USERNAME, then run:"
log "  cd ~/projects/myLinuxSetup && sudo envs/laptop/post-install.sh"
