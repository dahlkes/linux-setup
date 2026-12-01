# shellcheck shell=bash disable=SC2154
# NAS shares as NFSv4.1 automounts over Tailscale (no credentials on the laptop)
# pkgs: nfs-utils
# Sourced by post-install.sh.
#
# The NAS exports each share only to the laptop's Tailscale IP (envs/nas runbook), so nothing
# secret lives here. Mounts happen on first access and drop after 10 idle minutes. "hard", not
# "soft": the shares are writable, and nfs(5) warns that soft timeouts can silently corrupt data.
# The automount and x-systemd.mount-timeout keep an unreachable NAS from blocking the boot; an
# access while it is gone waits until it is back.

if [ -z "${NAS_HOST:-}" ]; then
  # Mounts from an earlier NAS_HOST go away too (the block stays as an empty marker).
  if grep -x '# BEGIN myos nas' /etc/fstab >/dev/null; then
    put_block /etc/fstab nas <<<"# no NAS_HOST in hosts/$HOST.env"
    if [ "$PUT_CHANGED" = 1 ]; then systemctl daemon-reload; fi
  fi
  log "NAS_HOST is empty in the host file, skipping"
  return 0
fi

step_packages

# x-systemd.after=tailscaled: at shutdown the shares are unmounted before Tailscale stops, so a hard
# mount can't hang the shutdown waiting for a NAS that is no longer reachable.
opts="nfs4 vers=4.1,_netdev,noauto,x-systemd.automount,x-systemd.idle-timeout=10min,x-systemd.mount-timeout=15s,x-systemd.after=tailscaled.service,hard 0 0"
lines=()
for share in ${NAS_SHARES:-}; do
  install -d "/mnt/nas/$share"
  lines+=("$NAS_HOST:${NAS_EXPORT_ROOT:-/volume1}/$share /mnt/nas/$share $opts")
done

put_block /etc/fstab nas < <(printf '%s\n' "${lines[@]}")

if [ "$PUT_CHANGED" = 1 ]; then
  systemctl daemon-reload
  systemctl restart remote-fs.target
fi
log "NAS shares: /mnt/nas/{${NAS_SHARES// /,}} via $NAS_HOST (needs Tailscale up and the NFS rules on the NAS)"
