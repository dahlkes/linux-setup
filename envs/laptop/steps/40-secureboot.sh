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

if grep -q '"setup_mode": *true' <<<"$status"; then
  sbctl enroll-keys -m
  log "keys enrolled"
elif ! grep -q '"secure_boot": *true' <<<"$status"; then
  warn "firmware is not in Setup Mode; if the keys are not enrolled yet, erase them in the BIOS first"
fi

# Enrolment on, fallback off; boot_apply rebuilds, enrolls the config and signs Limine.
install -d "$(dirname "$SECUREBOOT_MARK")"
touch "$SECUREBOOT_MARK"
boot_apply
if [ -e /boot/EFI/BOOT/BOOTX64.EFI ]; then
  rm -f /boot/EFI/BOOT/BOOTX64.EFI
  log "removed the unsigned fallback binary EFI/BOOT/BOOTX64.EFI"
fi

# Sign whatever is still unsigned (UKIs, the Limine binary); file names differ in case.
shopt -s nullglob nocaseglob
for f in /boot/EFI/limine/*.efi /boot/EFI/Linux/*.efi /boot/*/*.efi; do
  sbctl sign -s "$f" >/dev/null
done
shopt -u nocaseglob

if sbctl verify 2>&1 | grep -q '✗'; then
  sbctl verify || true
  die "some EFI files are not signed (see above); do not enable Secure Boot yet"
fi
sbctl verify || true
log "now enable Secure Boot in the BIOS, then check: sbctl status"
