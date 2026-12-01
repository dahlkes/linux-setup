# shellcheck shell=bash disable=SC2154
# Framework 13 (11th Gen): sleep mode, NVMe power, fingerprint, sensors, firmware tools
# pkgs: fprintd power-profiles-daemon iio-sensor-proxy framework-system fwupd
# Sourced by post-install.sh.
#
# Fingerprint needs the Goodix firmware update from Phase 0 (fwupdmgr) before fprintd works.

step_packages

# nvme.noacpi=1 lowers idle drain with several SSDs on this generation. MEM_SLEEP comes from the
# host file: s2idle by default; deep (S3) hung on suspend entry on this generation (BIOS 3.10).
cmdline 35-framework "nvme.noacpi=1 mem_sleep_default=${MEM_SLEEP:-s2idle}"

enable_now power-profiles-daemon.service

# Lock screen: hyprlock asks for the password and the fingerprint at the same time. When the finger
# matches, it cancels the password prompt, and pam_unix fails with a conversation error. The
# default stack (login → system-auth) counts that as a failed login, so three fingerprint unlocks
# within 15 minutes locked the account for 10 minutes (sudo and polkit then refuse the right
# password). This stack is system-auth's, except that a cancelled prompt ends it without being
# counted; a wrong password (PAM_AUTH_ERR) still is. libpam's pam_get_authtok turns the failed
# conversation into PAM_AUTHTOK_ERR, so the control is authtok_err, not conv_err. The package
# marks this file as a config file, so upgrades keep it (a changed upstream version shows up as
# .pacnew in os-doctor).
# hyprlock comes with myLinuxConfig (bootstrap), after the first run of this step. Writing the file
# before the package exists would make pacman refuse to install it ("exists in filesystem"), so
# this part waits; post-install.sh says to run this step again after the bootstrap.
if ! pacman -Q hyprlock >/dev/null 2>&1; then
  warn "hyprlock is not installed yet; run this step again after the bootstrap (PAM stack for fingerprint unlock)"
  return 0
fi
put /etc/pam.d/hyprlock <<'PAM'
#%PAM-1.0
# Managed by myLinuxSetup (envs/laptop/steps/35-framework.sh): a fingerprint unlock is no failed login.
auth       required                                 pam_faillock.so  preauth
auth       [success=1 authtok_err=die default=bad]  pam_unix.so      try_first_pass nullok
auth       [default=die]                            pam_faillock.so  authfail
auth       required                                 pam_faillock.so  authsucc
account    include                                  system-local-login
PAM
