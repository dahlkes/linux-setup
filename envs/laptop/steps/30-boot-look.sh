# shellcheck shell=bash disable=SC2154
# Silent boot behind Plymouth (themed LUKS prompt)
# pkgs: plymouth
# Sourced by post-install.sh.
#
# archinstall installed Plymouth with the bgrt theme (firmware logo + spinner). The palette-matched
# theme and the Limine colors come with the theme engine (Phase 2) and replace this baseline.

step_packages

theme=bgrt
if [ "$(plymouth-set-default-theme)" != "$theme" ]; then
  plymouth-set-default-theme "$theme"
  mark_boot_dirty
fi

# quiet + splash hide the kernel log; the low log levels keep systemd and udev from drawing over
# the splash; no blinking cursor between Limine and Plymouth.
cmdline 30-quiet "quiet splash loglevel=3 systemd.show_status=auto rd.udev.log_level=3 vt.global_cursor_default=0"
