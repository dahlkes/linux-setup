# shellcheck shell=bash disable=SC2154
# systemd initramfs + sd-encrypt, Limine managed by limine-mkinitcpio-hook (UKIs)
# aur: limine-mkinitcpio-hook
# Sourced by post-install.sh.
#
# archinstall sets up the busybox initramfs (encrypt hook, cryptdevice=) unless a FIDO2 key is used.
# We want the systemd initramfs (see write_mkinitcpio_hooks in lib.sh). From here on,
# limine-mkinitcpio-hook owns the Limine entries and builds UKIs.
#
# Order matters, every intermediate state must still boot:
#   1. crypttab.initramfs: sd-encrypt can unlock root with or without rd.luks on the cmdline, so
#      archinstall's old entries (root=/dev/mapper/root) keep working with a systemd initramfs.
#   2. HOOKS, cmdline drop-in, header, /etc/default/limine.
#   3. Only then the AUR hook package: installing it builds UKIs and entries right away.

# 1. The LUKS container that holds /, identified by its UUID (sd-encrypt needs UUID, not PARTUUID).
mapper=$(findmnt -no SOURCE / | sed 's/\[.*//')
luks_dev=$(cryptsetup status "$mapper" | awk '$1 == "device:" {print $2}')
[ -n "$luks_dev" ] || die "/ is not on a LUKS device ($mapper)"
luks_uuid=$(blkid -s UUID -o value "$luks_dev")
root_subvol=$(findmnt -no OPTIONS / | tr ',' '\n' | sed -n 's/^subvol=//p')

put /etc/crypttab.initramfs <<EOF
# Managed by myLinuxSetup (envs/laptop/steps/10-boot.sh)
root  UUID=$luks_uuid  none  discard
EOF
if [ "$PUT_CHANGED" = 1 ]; then mark_boot_dirty; fi

# 2.
write_mkinitcpio_hooks
cmdline 10-root "root=/dev/mapper/root rootflags=subvol=${root_subvol:-/@} rw"

# Header for /boot/limine.conf. boot_apply swaps it in only after backing up the working config;
# limine-update then appends the managed entries.
put "$LIMINE_HEADER" <<'EOF'
# Header managed by myLinuxSetup (envs/laptop/steps/10-boot.sh); entries below by limine-update.
timeout: 3
remember_last_entry: yes
EOF
if [ "$PUT_CHANGED" = 1 ] || ! grep -qs 'myLinuxSetup' /boot/limine.conf; then mark_boot_dirty; fi
write_default_limine

# 3.
step_packages
# The hook package may bring sd-btrfs-overlayfs; add it now that it can be found.
write_mkinitcpio_hooks
