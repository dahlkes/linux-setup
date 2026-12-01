#!/usr/bin/env bash
# Stage 2: hand a freshly provisioned system over to myLinuxConfig (chezmoi).
# Self-contained on purpose (no `source`), so it also works via curl | bash:
#   bash <(curl -fsSL https://raw.githubusercontent.com/dahlkes/linux-setup/main/lib/bootstrap.sh) <machine>
#
# Usage: bootstrap.sh [--dry-run] <machine>
#   machine: wsl | laptop | pi-kiosk | pi-server   (must match `machine` in myLinuxConfig)
# Env:
#   CONFIG_REPO  git URL of myLinuxConfig (default: GitHub via SSH, see below)
#   GITHUB_USER  GitHub account that owns myLinuxConfig
#   GPG_KEY      ID of the GPG key that decrypts myLinuxConfig's encrypted files (optional: only
#                used to warn early when it is missing)
set -euo pipefail

MACHINES=(wsl laptop pi-kiosk pi-server)
GITHUB_USER=${GITHUB_USER:-dahlkes}
CONFIG_REPO=${CONFIG_REPO:-git@github.com:${GITHUB_USER}/linux-config.git}
GPG_KEY=${GPG_KEY:-}

dry_run=false
log() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}
run() {
  if $dry_run; then
    printf '[dry-run] %q' "$1" >&2
    shift
    printf ' %q' "$@" >&2
    printf '\n' >&2
  else
    "$@"
  fi
}

usage() {
  echo "usage: $0 [--dry-run] <machine>   (${MACHINES[*]})" >&2
  exit 2
}

# Everything runs from main, called on the last line: with `bash <(curl …)` a download cut off
# halfway only defines part of a function and runs nothing, instead of running half the script.
main() {
  [ "${1:-}" = "--dry-run" ] && dry_run=true && shift
  [ $# -eq 1 ] || usage
  machine=$1
  [[ " ${MACHINES[*]} " == *" $machine "* ]] || die "unknown machine '$machine' (allowed: ${MACHINES[*]})"
  [ "$(id -u)" -ne 0 ] || die "run as the target user, not root (sudo is used where needed)"

  # shellcheck disable=SC1091
  . /etc/os-release
  log "machine=$machine distro=$ID config=$CONFIG_REPO"

  case $ID in
    arch)
      run sudo pacman -Syu --needed --noconfirm git chezmoi gnupg openssh
      chezmoi=chezmoi
      ;;
    raspbian | debian)
      run sudo apt-get update
      run sudo apt-get install -y git gnupg curl ca-certificates
      # Debian's chezmoi lags behind; the official installer has armv6/armv7 builds.
      if ! command -v chezmoi >/dev/null 2>&1; then
        installer=$(curl -fsLS get.chezmoi.io) || die "could not download the chezmoi installer"
        run sh -c "$installer" -- -b "$HOME/.local/bin"
      fi
      chezmoi=$(command -v chezmoi || echo "$HOME/.local/bin/chezmoi")
      ;;
    *) die "unsupported distro: $ID" ;;
  esac

  # The private config repo needs an SSH key GitHub accepts: your personal key on laptop/WSL,
  # the read-only deploy key (placed at first boot) on Pis.
  # `ssh -T git@github.com` exits 1 even when the login works (GitHub gives no shell), so the
  # message decides, not the exit code (with pipefail a pipe into grep would always fail).
  if [[ $CONFIG_REPO == git@github.com:* ]] && ! $dry_run; then
    ssh_out=$(ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1 || true)
    [[ $ssh_out == *"successfully authenticated"* ]] ||
      die "GitHub SSH auth failed - add your key (ssh -T git@github.com) or set CONFIG_REPO"
  fi

  # Pis run unattended: answer chezmoi's prompts up front (texts must match home/.chezmoi.toml.tmpl).
  init_args=(--promptChoice "Machine type=$machine")
  case $machine in
    pi-*) init_args+=(--promptBool "Set up mail=false" --promptString "Emacs repo URL=") ;;
    *) ;;
  esac

  if [[ -z $GPG_KEY || $machine == pi-* ]] || gpg --list-secret-keys "$GPG_KEY" >/dev/null 2>&1; then
    :
  else
    log "warning: GPG key $GPG_KEY missing - encrypted files will fail (gpg --import first)"
  fi

  run "$chezmoi" init --apply "${init_args[@]}" "$CONFIG_REPO"
  log "done - future updates: chezmoi update"
}

main "$@"
