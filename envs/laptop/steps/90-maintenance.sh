# shellcheck shell=bash disable=SC2154
# Timers: TRIM, btrfs scrub, pacman cache, mirrors, firmware metadata, systemd-oomd
# pkgs: pacman-contrib reflector fwupd
# Sourced by post-install.sh.

step_packages

put /etc/xdg/reflector/reflector.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/90-maintenance.sh)
--save /etc/pacman.d/mirrorlist
--protocol https
--country Germany,Netherlands,Austria
--latest 10
--sort rate
EOF

# btrfs-scrub@-.timer: monthly scrub of the filesystem mounted at / ("-" is the escaped path).
enable_now fstrim.timer btrfs-scrub@-.timer paccache.timer reflector.timer fwupd-refresh.timer \
  systemd-oomd.service
