# shellcheck shell=bash disable=SC2154
# firewalld zones, Tailscale, MAC privacy, sysctl hardening, persistent journal
# pkgs: firewalld tailscale
# Sourced by post-install.sh.
#
# Zones: public (default, every new network): nothing inbound. home (trusted Wi-Fi, assigned per
# connection): KDE Connect + Syncthing. tailnet (tailscale0): the same, so the phone also works
# away from home. No sshd; use Tailscale SSH if remote shell access is ever needed.

step_packages
enable_now firewalld.service tailscaled.service

fw() { firewall-cmd --permanent "$@" >/dev/null; }
firewall-cmd --set-default-zone=public >/dev/null
# public keeps only dhcpv6-client (needed for IPv6 addresses); drops ssh and anything else.
for svc in $(firewall-cmd --permanent --zone=public --list-services); do
  if [ "$svc" != dhcpv6-client ]; then fw --zone=public --remove-service="$svc"; fi
done
# …and no open ports (e.g. KDE Connect's 1714-1764 added by hand; it belongs in home/tailnet).
for port in $(firewall-cmd --permanent --zone=public --list-ports); do
  fw --zone=public --remove-port="$port"
done
if ! firewall-cmd --permanent --get-zones | tr ' ' '\n' | grep -x tailnet >/dev/null; then fw --new-zone=tailnet; fi
fw --zone=tailnet --add-interface=tailscale0
for zone in home tailnet; do
  for svc in kdeconnect syncthing; do fw --zone="$zone" --add-service="$svc"; done
  # firewalld's own home zone also allows ssh and samba-client: keep only what is ours (mdns:
  # KDE Connect discovery, dhcpv6-client: IPv6 addresses).
  for svc in $(firewall-cmd --permanent --zone="$zone" --list-services); do
    case $svc in
      dhcpv6-client | mdns | kdeconnect | syncthing) ;;
      *) fw --zone="$zone" --remove-service="$svc" ;;
    esac
  done
done
firewall-cmd --reload >/dev/null
log "firewall: public (default) closed; home + tailnet allow KDE Connect and Syncthing"

# A random MAC per network that stays the same on that network (not trackable across networks).
# Wi-Fi runs on NetworkManager's iwd backend (archinstall nm_iwd), where iwd itself picks the
# address, so the Wi-Fi side is configured in iwd; NetworkManager covers Ethernet.
put /etc/iwd/main.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/50-network-security.sh)
[General]
AddressRandomization=network
EOF
if [ "$PUT_CHANGED" = 1 ]; then systemctl try-restart iwd.service; fi
put /etc/NetworkManager/conf.d/10-myos-privacy.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/50-network-security.sh)
[connection]
ethernet.cloned-mac-address=stable
EOF
if [ "$PUT_CHANGED" = 1 ]; then systemctl reload NetworkManager; fi
log "check after joining two networks: ip link (the Wi-Fi MAC differs per network)"

put /etc/sysctl.d/90-myos-hardening.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/50-network-security.sh)
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.yama.ptrace_scope = 1
EOF
if [ "$PUT_CHANGED" = 1 ]; then sysctl --system >/dev/null; fi

if systemctl is-enabled sshd.service >/dev/null 2>&1; then systemctl disable --now sshd.service; fi

put /etc/systemd/journald.conf.d/10-myos.conf <<'EOF'
# Managed by myLinuxSetup (envs/laptop/steps/50-network-security.sh)
[Journal]
Storage=persistent
SystemMaxUse=500M
EOF
if [ "$PUT_CHANGED" = 1 ]; then systemctl restart systemd-journald; fi

if ! tailscale status >/dev/null 2>&1; then
  log "log in to Tailscale once: sudo tailscale up --operator=$TARGET_USER"
fi
log "mark trusted Wi-Fi as home: nmcli connection modify <name> connection.zone home"
