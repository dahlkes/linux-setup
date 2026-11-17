# shellcheck shell=bash disable=SC2154
# systemd initramfs + sd-encrypt, Limine managed by limine-mkinitcpio-hook (UKIs)
# Sourced by post-install.sh.
#
# archinstall sets up the busybox initramfs (encrypt hook, cryptdevice=) unless a FIDO2 key is used.
# We want the systemd initramfs: Plymouth draws the LUKS prompt, and hibernate resumes via the
# HibernateLocation EFI variable (no resume= / resume_offset for the btrfs swapfile).
# From here on, limine-mkinitcpio-hook owns the Limine entries and builds UKIs, which keeps the
# cmdline inside the signed image once Secure Boot is on (40-secureboot).

aur limine-mkinitcpio-hook

put /etc/mkinitcpio.conf.d/10-myos.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/10-boot.sh). Overrides HOOKS from mkinitcpio.conf.
HOOKS=(base systemd plymouth autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)
EOF
if [ "$PUT_CHANGED" = 1 ]; then mark_boot_dirty; fi

# The LUKS container that holds /, identified by its UUID (sd-encrypt needs UUID, not PARTUUID).
mapper=$(findmnt -no SOURCE / | sed 's/\[.*//')
luks_dev=$(cryptsetup status "$mapper" | awk '$1 == "device:" {print $2}')
[ -n "$luks_dev" ] || die "/ is not on a LUKS device ($mapper)"
luks_uuid=$(blkid -s UUID -o value "$luks_dev")
root_subvol=$(findmnt -no OPTIONS / | tr ',' '\n' | sed -n 's/^subvol=//p')

# The LUKS volume goes into crypttab.initramfs, not the cmdline: sd-encrypt reads it, and both
# archinstall's old entries (root=/dev/mapper/root) and the new UKIs can unlock with it. If
# limine-update ever fails, the restored old entries still boot.
put /etc/crypttab.initramfs <<EOF
# Managed by myLinuxSetup (envs/laptop/steps/10-boot.sh)
root  UUID=$luks_uuid  none  discard
EOF
if [ "$PUT_CHANGED" = 1 ]; then mark_boot_dirty; fi

cmdline 10-root "root=/dev/mapper/root rootflags=subvol=${root_subvol:-/@} rw"

# Header for /boot/limine.conf. boot_apply swaps it in (replacing archinstall's hand-written
# entries) only after backing up the working config; limine-update then appends the managed entries.
put "$LIMINE_HEADER" <<'EOF'
# Header managed by myLinuxSetup (envs/laptop/steps/10-boot.sh); entries below by limine-update.
timeout: 3
remember_last_entry: yes
EOF
if [ "$PUT_CHANGED" = 1 ] || ! grep -q 'myLinuxSetup' /boot/limine.conf; then mark_boot_dirty; fi
