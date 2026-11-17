# shellcheck shell=bash
# Shared helpers for envs/* scripts. Source it: . "$(dirname "$0")/../../lib/common.sh"
# lib/bootstrap.sh deliberately does NOT use this file (it must work via curl | bash).

log() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}

require_root() { [ "$(id -u)" -eq 0 ] || die "must run as root"; }
require_cmd() {
  local c
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || die "missing command: $c"; done
}

# Prints arch | raspbian | debian | ...
distro_id() { (. /etc/os-release && echo "$ID"); }

# Load hosts/<name>.env into the environment and check the required keys.
load_host() {
  local root file
  root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
  file="$root/hosts/$1.env"
  [ -f "$file" ] || die "no host file: hosts/$1.env"
  set -a
  # shellcheck disable=SC1090
  . "$file"
  set +a
  : "${ENV:?ENV missing in $file}" "${MACHINE:?MACHINE missing in $file}" "${HOST:?HOST missing in $file}"
}
