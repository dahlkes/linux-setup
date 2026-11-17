# shellcheck shell=bash disable=SC2154
# Secure Boot with own keys via sbctl (BIOS must be in Setup Mode)
# manual
# Sourced by post-install.sh; runs only when named: sudo envs/laptop/post-install.sh secureboot
#
# Signed: Limine's EFI binary and the UKIs. The UKIs embed the kernel cmdline, so a changed
# limine.conf can't alter it. sbctl's pacman hook and mkinitcpio post hook re-sign on updates.
# No `limine enroll-config`: limine-snapper-sync rewrites limine.conf after every snapshot, and an
# enrolled config hash would then stop the machine from booting.
# -m keeps Microsoft's keys, which the firmware needs for option ROMs (Thunderbolt, GPU).

pkg sbctl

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

shopt -s nullglob
for f in /boot/EFI/BOOT/BOOTX64.EFI /boot/EFI/limine/*.EFI /boot/EFI/Linux/*.efi; do
  sbctl sign -s "$f"
done

sbctl verify || true
log "now enable Secure Boot in the BIOS, then check: sbctl status"
