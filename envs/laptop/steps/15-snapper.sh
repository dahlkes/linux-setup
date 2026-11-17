# shellcheck shell=bash disable=SC2154
# snapper for / and /home, snap-pac, bootable snapshots via limine-snapper-sync
# pkgs: snapper snap-pac btrfs-progs inotify-tools
# aur: limine-snapper-sync
# Sourced by post-install.sh. limine-snapper-sync reads ROOT_SNAPSHOTS_PATH from /etc/default/limine
# (written by lib.sh), so its own config file stays untouched.

step_packages
# In case sd-btrfs-overlayfs came with limine-snapper-sync rather than the hook package.
write_mkinitcpio_hooks

# snapper create-config refuses an existing .snapshots, but archinstall already mounted our own
# @snapshots / @home_snaps subvolumes there (flat layout, so rollbacks don't nest snapshots).
# Standard workaround: unmount, let snapper create its config, drop its nested subvolume, remount
# ours. Each command checks the state first, so a run that stopped halfway can simply be repeated.
snapper_config() { # <name> <mountpoint>
  local name=$1 mp=$2 snaps="${2%/}/.snapshots"
  findmnt -s "$snaps" >/dev/null || die "$snaps is not in /etc/fstab (expected an archinstall subvolume)"
  if ! snapper --no-dbus -c "$name" get-config >/dev/null 2>&1; then
    if mountpoint -q "$snaps"; then umount "$snaps"; fi
    if [ -d "$snaps" ] && [ -z "$(ls -A "$snaps")" ]; then rmdir "$snaps"; fi
    snapper --no-dbus -c "$name" create-config "$mp"
    log "snapper config '$name' for $mp"
    mark_boot_dirty
  fi
  # snapper's own nested subvolume (if create-config just made one) gives way to ours.
  if ! mountpoint -q "$snaps"; then
    if btrfs subvolume show "$snaps" >/dev/null 2>&1; then btrfs subvolume delete "$snaps"; fi
    mkdir -p "$snaps"
    mount "$snaps"
  fi
  chmod 750 "$snaps"
}
snapper_config root /
snapper_config home /home

# root: only pre/post pairs from snap-pac. home: hourly timeline, kept for 7 days.
snapper --no-dbus -c root set-config \
  TIMELINE_CREATE=no NUMBER_CLEANUP=yes NUMBER_LIMIT=10 NUMBER_LIMIT_IMPORTANT=5
snapper --no-dbus -c home set-config \
  TIMELINE_CREATE=yes TIMELINE_CLEANUP=yes TIMELINE_LIMIT_HOURLY=24 TIMELINE_LIMIT_DAILY=7 \
  TIMELINE_LIMIT_WEEKLY=0 TIMELINE_LIMIT_MONTHLY=0 TIMELINE_LIMIT_YEARLY=0 \
  NUMBER_LIMIT=10 "ALLOW_USERS=$TARGET_USER" SYNC_ACL=yes

# updatedb would otherwise index every snapshot.
if [ -f /etc/updatedb.conf ] && ! grep -q '\.snapshots' /etc/updatedb.conf; then
  sed -i 's|^PRUNENAMES = "|PRUNENAMES = ".snapshots |' /etc/updatedb.conf
fi

enable_now snapper-timeline.timer snapper-cleanup.timer limine-snapper-sync.service
