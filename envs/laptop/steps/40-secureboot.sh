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

# Only go on when the firmware will trust what we sign: it is in Setup Mode (we enroll now), or our
# keys are already in (an earlier run enrolled them, or Secure Boot is on). Otherwise turning Secure
# Boot on afterwards would reject Limine and the laptop would not boot, so stop before anything changes.
enrolled=false
if grep -q '"setup_mode": *true' <<<"$status"; then
  sbctl enroll-keys -m
  enrolled=true
  install -d "$(dirname "$SECUREBOOT_KEYS_MARK")"
  touch "$SECUREBOOT_KEYS_MARK"
  log "keys enrolled"
elif grep -q '"secure_boot": *true' <<<"$status" || [ -e "$SECUREBOOT_KEYS_MARK" ]; then
  log "keys already enrolled"
else
  die "firmware is not in Setup Mode and our keys are not enrolled: erase the Secure Boot keys in the BIOS (Setup Mode), then run this step again"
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

# Sign whatever is still unsigned (UKIs, the Limine binary); file names differ in case. sbctl
# remembers the files (-s), and its pacman hook re-signs them after updates. If a file pinned by
# checksum in limine.conf changed here, limine-update runs again so the entries and the enrolled
# config match the signed files.
before=$(sbctl verify 2>&1 || true)
shopt -s nullglob nocaseglob
for f in /boot/EFI/limine/*.efi /boot/EFI/Linux/*.efi /boot/*/*.efi; do
  sbctl sign -s "$f" >/dev/null
done
shopt -u nocaseglob
if grep '✗' <<<"$before" | grep -v '/limine_history/' >/dev/null; then
  log "signed files that were unsigned; refreshing the Limine entries"
  limine-update
fi

# fwupd's EFI helper installs firmware capsules (Framework BIOS updates via LVFS). Unsigned, the
# firmware refuses it once Secure Boot is on. fwupd uses the .signed copy when it exists.
if [ -f /usr/lib/fwupd/efi/fwupdx64.efi ]; then
  sbctl sign -s -o /usr/lib/fwupd/efi/fwupdx64.efi.signed /usr/lib/fwupd/efi/fwupdx64.efi >/dev/null
fi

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
