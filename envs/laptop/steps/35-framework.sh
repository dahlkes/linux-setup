# shellcheck shell=bash disable=SC2154
# Framework 13 (11th Gen): sleep mode, NVMe power, fingerprint, sensors, firmware tools
# pkgs: fprintd power-profiles-daemon iio-sensor-proxy framework-system fwupd
# Sourced by post-install.sh.
#
# Fingerprint needs the Goodix firmware update from Phase 0 (fwupdmgr) before fprintd works.

step_packages

# nvme.noacpi=1 lowers idle drain with several SSDs on this generation. MEM_SLEEP comes from the
# host file: deep (S3) vs s2idle, decided by measuring overnight drain (target < 1 %/h).
cmdline 35-framework "nvme.noacpi=1 mem_sleep_default=${MEM_SLEEP:-deep}"

enable_now power-profiles-daemon.service
