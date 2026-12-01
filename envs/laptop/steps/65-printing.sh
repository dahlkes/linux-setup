# shellcheck shell=bash disable=SC2154
# Printing: CUPS (socket-activated) with HP's driver, driverless printers found via Avahi/mDNS
# pkgs: cups hplip system-config-printer avahi nss-mdns
# Sourced by post-install.sh.
#
# Network printers show up driverless (IPP Everywhere) in system-config-printer or `lpstat -e`;
# older HP models get their PPD from hplip (`hp-setup -i <ip>`). Discovery only works where the
# firewall allows mDNS (home and tailnet zones, 50-network-security); public stays closed.
# CUPS admin actions are allowed for wheel (cups-files.conf SystemGroup).

step_packages

# Avahi only browses: the laptop announces neither its name nor services on any network.
if ! grep -x 'disable-publishing=yes' /etc/avahi/avahi-daemon.conf >/dev/null; then
  sed -i 's/^#\?disable-publishing=.*/disable-publishing=yes/' /etc/avahi/avahi-daemon.conf
  # No such line at all (changed upstream default file): add it to [publish].
  if ! grep -x 'disable-publishing=yes' /etc/avahi/avahi-daemon.conf >/dev/null; then
    sed -i '/^\[publish\]/a disable-publishing=yes' /etc/avahi/avahi-daemon.conf
  fi
  log "avahi: publishing disabled"
  systemctl try-restart avahi-daemon.service
fi
enable_now avahi-daemon.service cups.socket

# Resolve printer.local names (systemd-resolved isn't used). mdns_minimal goes before resolve, so
# .local names are answered by Avahi and never leak to the DNS server.
if ! grep '^hosts:.*mdns_minimal' /etc/nsswitch.conf >/dev/null; then
  sed -i 's/^\(hosts:.*\)\bresolve\b/\1mdns_minimal [NOTFOUND=return] resolve/' /etc/nsswitch.conf
  if grep '^hosts:.*mdns_minimal' /etc/nsswitch.conf >/dev/null; then
    log "nsswitch: mdns_minimal added to hosts"
  else
    warn "nsswitch: no 'resolve' in the hosts line, add mdns_minimal [NOTFOUND=return] by hand"
  fi
fi
log "add the printer: system-config-printer, or hp-setup -i <printer-ip> for older HP models"
