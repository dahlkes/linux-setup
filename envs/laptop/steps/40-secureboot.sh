# shellcheck shell=bash disable=SC2154
# Secure Boot with own keys via sbctl (BIOS must be in Setup Mode)
# manual
# pkgs: sbctl
# Sourced by post-install.sh; runs only when named: sudo envs/laptop/post-install.sh secureboot
#
# What protects the boot chain (limine-entry-tool / Limine docs):
# - Limine treats Secure Boot as inactive unless a config checksum is enrolled. So
#   ENABLE_ENROLL_LIMINE_CONFIG=yes (lib.sh, via $SECUREBOOT_MARK): limine-update and
#   limine-snapper-sync re-enroll the checksum after every change and then sign the binary.
# - With sbctl + snapper the UKIs are built *without* an embedded cmdline (snapshots need their
#   own); the enrolled limine.conf is what protects the cmdline.
# - The fallback binary (EFI/BOOT/BOOTX64.EFI) is switched off: it would be overwritten unsigned
#   on every update, and without an enrolled checksum it would boot an unverified config.
# - -m keeps Microsoft's keys, which the firmware needs for option ROMs (Thunderbolt, GPU).
# If the firmware ever loses the boot entry (BIOS update), boot the Arch ISO, unlock and chroot
# (envs/laptop/README.md, Recovery) and run `limine-install`.

step_packages

status=$(sbctl status --json)
if ! grep -q '"installed": *true' <<<"$status"; then
  sbctl create-keys
fi

enrolled=false
if grep -q '"setup_mode": *true' <<<"$status"; then
  sbctl enroll-keys -m
  enrolled=true
  log "keys enrolled"
elif ! grep -q '"secure_boot": *true' <<<"$status"; then
  warn "firmware is not in Setup Mode; if the keys are not enrolled yet, erase them in the BIOS first"
fi

# Enrolment on, fallback off; boot_apply rebuilds, enrolls the config and signs Limine.
install -d "$(dirname "$SECUREBOOT_MARK")"
touch "$SECUREBOOT_MARK"
boot_apply
# Both unsigned fallback binaries (archinstall also installs the 32-bit one, useless on x86_64).
for f in /boot/EFI/BOOT/BOOTX64.EFI /boot/EFI/BOOT/BOOTIA32.EFI; do
  if [ -e "$f" ]; then
    rm -f "$f"
    log "removed the unsigned fallback binary ${f#/boot/}"
  fi
done

# Sign whatever is still unsigned (UKIs, the Limine binary); file names differ in case.
shopt -s nullglob nocaseglob
for f in /boot/EFI/limine/*.efi /boot/EFI/Linux/*.efi /boot/*/*.efi; do
  sbctl sign -s "$f" >/dev/null
done
shopt -u nocaseglob

# Snapshot entries boot a copy of the kernel image from the time of the snapshot
# (limine_history/), pinned by its checksum in limine.conf. Copies from before this step are
# unsigned and must stay as they are (signing changes the checksum), so those snapshots won't boot
# with Secure Boot on; they age out after MAX_SNAPSHOT_ENTRIES. A fresh snapshot right after the
# enrolment gets a signed copy, so there is a bootable snapshot from the start.
if $enrolled && command -v snapper >/dev/null 2>&1; then
  snapper -c root create --cleanup-algorithm number --description "Secure Boot enabled"
  if command -v limine-snapper-sync >/dev/null 2>&1; then limine-snapper-sync || warn "limine-snapper-sync failed"; fi
fi

# Read the whole output first and never pipe into "grep -q": it exits at the first match, the
# writer dies of SIGPIPE, and with pipefail the check never fires (the bug this replaces).
verify=$(sbctl verify 2>&1 || true)
printf '%s\n' "$verify"
if grep '✗' <<<"$verify" | grep -v '/limine_history/' >/dev/null; then
  die "some EFI files are not signed (see above); do not enable Secure Boot yet"
fi
if grep '✗' <<<"$verify" | grep '/limine_history/' >/dev/null; then
  warn "snapshots from before Secure Boot keep unsigned kernel images and won't boot with it on;"
  warn "newer snapshots are signed, the old ones drop out of the Limine menu over time"
fi
log "now enable Secure Boot in the BIOS, then check: sbctl status"
