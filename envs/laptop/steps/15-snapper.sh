# shellcheck shell=bash disable=SC2154
# snapper for / and /home, snap-pac, bootable snapshots via limine-snapper-sync
# Sourced by post-install.sh.

pkg snapper snap-pac btrfs-progs inotify-tools
aur limine-snapper-sync

# snapper create-config refuses an existing .snapshots, but archinstall already mounted our own
# @snapshots / @home_snaps subvolumes there (flat layout, so rollbacks don't nest snapshots).
# Standard workaround: unmount, let snapper create its config, drop its nested subvolume, remount ours.
snapper_config() { # <name> <mountpoint>
  local name=$1 mp=$2 snaps="${2%/}/.snapshots"
  if snapper --no-dbus -c "$name" get-config >/dev/null 2>&1; then return; fi
  findmnt -s "$snaps" >/dev/null || die "$snaps is not in /etc/fstab (expected an archinstall subvolume)"
  if mountpoint -q "$snaps"; then umount "$snaps"; fi
  rmdir "$snaps"
  snapper --no-dbus -c "$name" create-config "$mp"
  btrfs subvolume delete "$snaps"
  mkdir "$snaps"
  mount "$snaps"
  chmod 750 "$snaps"
  log "snapper config '$name' for $mp"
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

# limine-snapper-sync defaults to snapshots nested in @; ours are the flat @snapshots subvolume.
conf=/etc/limine-snapper-sync.conf
if [ -f "$conf" ] && grep -qE '^#?\s*ROOT_SNAPSHOTS_PATH=' "$conf"; then
  sed -i -E 's|^#?\s*ROOT_SNAPSHOTS_PATH=.*|ROOT_SNAPSHOTS_PATH="/@snapshots"|' "$conf"
else
  warn "set ROOT_SNAPSHOTS_PATH=\"/@snapshots\" in $conf by hand (key not found)"
fi

# updatedb would otherwise index every snapshot.
if [ -f /etc/updatedb.conf ] && ! grep -q '\.snapshots' /etc/updatedb.conf; then
  sed -i 's|^PRUNENAMES = "|PRUNENAMES = ".snapshots |' /etc/updatedb.conf
fi

enable_now snapper-timeline.timer snapper-cleanup.timer limine-snapper-sync.service
mark_boot_dirty
