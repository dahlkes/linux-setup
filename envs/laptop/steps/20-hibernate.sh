# shellcheck shell=bash disable=SC2154
# Swapfile for hibernate, lid → suspend-then-hibernate after 90 min, hibernate on critical battery
# pkgs: upower
# Sourced by post-install.sh.
#
# zram (priority 100, from archinstall) does the everyday swapping. The swapfile on @swap only
# exists so the RAM image fits for hibernate; it gets the lowest priority. Resume works through the
# systemd initramfs (10-boot) and the HibernateLocation EFI variable, so no resume_offset is needed.
# No kernel lockdown: it would block hibernate.

step_packages

swapfile=/swap/swapfile
mountpoint -q /swap || die "/swap is not mounted (expected the @swap subvolume)"

if [ ! -f "$swapfile" ]; then
  mem_kib=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
  size_gib=$(((mem_kib + 1024 * 1024 - 1) / 1024 / 1024 + 1)) # RAM rounded up + 1 GiB
  btrfs filesystem mkswapfile --size "${size_gib}g" --uuid clear "$swapfile"
  log "created ${size_gib} GiB $swapfile"
fi

if ! grep -q "^$swapfile " /etc/fstab; then
  printf '%s none swap defaults,pri=0 0 0\n' "$swapfile" >>/etc/fstab
  log "added $swapfile to /etc/fstab"
fi
if ! swapon --show=NAME --noheadings | grep -x "$swapfile" >/dev/null; then swapon -p 0 "$swapfile"; fi

put /etc/systemd/sleep.conf.d/10-myos.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/20-hibernate.sh)
[Sleep]
HibernateDelaySec=90min
EOF

# The power key opens the power menu in niri (XF86PowerOff); a long press still powers off.
# Lid on AC also suspends-then-hibernates: closed on the charger and then unplugged (into the bag),
# plain suspend would drain the battery in s2idle until the laptop dies. On AC it never hibernates
# (systemd only hibernates on battery), so at the desk this behaves like suspend.
put /etc/systemd/logind.conf.d/10-myos.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/20-hibernate.sh)
[Login]
HandleLidSwitch=suspend-then-hibernate
HandleLidSwitchExternalPower=suspend-then-hibernate
HandleLidSwitchDocked=ignore
HandlePowerKey=ignore
HandlePowerKeyLongPress=poweroff
EOF
if [ "$PUT_CHANGED" = 1 ]; then
  # Restarting logind would end the running graphical session; a reload is enough.
  systemctl kill -s HUP systemd-logind
fi

# Critical battery: hibernate instead of UPower's default (hybrid sleep, which keeps draining in
# s2idle). upowerd is D-Bus activated; enabled, it also runs when no client has asked for it yet,
# so the action always fires.
put /etc/UPower/UPower.conf.d/10-myos.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/20-hibernate.sh)
[UPower]
UsePercentageForPolicy=true
PercentageLow=15.0
PercentageCritical=7.0
PercentageAction=4.0
CriticalPowerAction=Hibernate
EOF
if [ "$PUT_CHANGED" = 1 ]; then systemctl try-restart upower.service; fi
enable_now upower.service

if [ ! -d /sys/firmware/efi/efivars ]; then warn "no EFI variables: resume via HibernateLocation won't work"; fi
