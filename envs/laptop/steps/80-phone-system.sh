# shellcheck shell=bash disable=SC2154
# Phone support: v4l2loopback webcam for scrcpy, adb access
# pkgs: v4l2loopback-dkms linux-headers linux-lts-headers android-tools android-udev
# Sourced by post-install.sh.
#
# `scrcpy --video-source=camera --v4l2-sink=/dev/video10` turns the phone camera into a webcam that
# browsers see as "Phone Camera". exclusive_caps=1 is required for Chromium-based browsers.

step_packages

put /etc/modules-load.d/v4l2loopback.conf <<'EOF'
v4l2loopback
EOF
put /etc/modprobe.d/v4l2loopback.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/80-phone-system.sh)
options v4l2loopback devices=1 video_nr=10 card_label="Phone Camera" exclusive_caps=1
EOF
if ! lsmod | grep '^v4l2loopback' >/dev/null; then modprobe v4l2loopback || warn "v4l2loopback not loaded (reboot after a kernel update)"; fi

# Older android-udev versions grant USB access via the adbusers group; newer ones via uaccess.
if getent group adbusers >/dev/null && ! id -nG "$TARGET_USER" | tr ' ' '\n' | grep -x adbusers >/dev/null; then
  usermod -aG adbusers "$TARGET_USER"
  log "added $TARGET_USER to adbusers (log in again)"
fi
