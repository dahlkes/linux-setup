#!/usr/bin/env bash
# Layer 1 for the laptop: run on the installed system after the first boot. Idempotent.
#
# Usage: sudo envs/laptop/post-install.sh [--host NAME] [step...]
#        envs/laptop/post-install.sh --list [--host NAME]
#
# Without steps it runs every automatic step in order. Steps are envs/laptop/steps/NN-name.sh and
# can be named in full (10-boot) or short (boot). Steps marked "# manual" (Secure Boot) only run when
# named. --host defaults to this machine's hostname.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$here/../../lib/common.sh"
# shellcheck source=envs/laptop/lib.sh
. "$here/lib.sh"

list=false
host=
while [ $# -gt 0 ]; do
  case $1 in
    --list) list=true ;;
    --host)
      host=${2:?--host needs a name}
      shift
      ;;
    -h | --help)
      sed -n '2,9s/^# \{0,1\}//p' "$0"
      exit 0
      ;;
    -*) die "unknown option: $1" ;;
    *) break ;;
  esac
  shift
done
[ -n "$host" ] || host=$(cat /etc/hostname 2>/dev/null || hostname)
load_host "$host"
[ "$ENV" = laptop ] || die "hosts/$host.env is ENV=$ENV, not laptop"

mapfile -t all < <(find "$here/steps" -name '[0-9][0-9]-*.sh' | sort)
is_manual() { grep -q '^# manual' "$1"; }

if $list; then
  for s in "${all[@]}"; do
    name=$(basename "$s" .sh)
    desc=$(sed -n '2s/^# //p' "$s")
    printf '  %-20s %s%s\n' "$name" "$desc" "$(is_manual "$s" && echo ' (manual)')"
  done
  exit 0
fi

selected=()
if [ $# -eq 0 ]; then
  for s in "${all[@]}"; do is_manual "$s" || selected+=("$s"); done
else
  for want in "$@"; do
    match=
    for s in "${all[@]}"; do
      name=$(basename "$s" .sh)
      [ "$name" = "$want" ] || [ "${name#[0-9][0-9]-}" = "$want" ] && match=$s
    done
    [ -n "$match" ] || die "unknown step: $want (see --list)"
    selected+=("$match")
  done
fi

require_root
[ "$(distro_id)" = arch ] || die "the laptop env expects Arch Linux"
[ -n "$TARGET_USER" ] || die "run via sudo from your user account (AUR builds and user groups need it)"
if [ -e "$BOOT_DIRTY" ]; then log "a previous run did not finish its boot update; it runs at the end"; fi

# The repo packages of all selected steps in one transaction: one snap-pac snapshot pair and one
# initramfs rebuild instead of one per step (the DKMS module of 80-phone-system would otherwise
# trigger a rebuild halfway through). AUR packages stay in their steps: installing
# limine-mkinitcpio-hook builds the UKIs right away, so 10-boot installs it only after writing
# the crypttab, the cmdline and /etc/default/limine.
repo_pkgs=""
for s in "${selected[@]}"; do repo_pkgs+=" $(step_header "$s" pkgs)"; done
# shellcheck disable=SC2086 # word list from the step headers
if [ -n "${repo_pkgs// /}" ]; then
  log "installing packages:$repo_pkgs"
  pkg $repo_pkgs
fi

for s in "${selected[@]}"; do
  log "step $(basename "$s" .sh)"
  # Each step runs in its own subshell, so one step's variables and traps can't leak into the next.
  (
    set -euo pipefail
    export STEP_FILE=$s
    # shellcheck disable=SC1090
    . "$s"
  )
done

# boot_apply clears the flag only when the rebuild succeeded.
if [ -e "$BOOT_DIRTY" ]; then boot_apply; fi

log "done."
if ! command -v chezmoi >/dev/null 2>&1; then
  log "next, as $TARGET_USER: GPG_KEY=<key-id> lib/bootstrap.sh laptop"
  log "then: sudo envs/laptop/post-install.sh session framework   (autologin into niri, hyprlock PAM)"
fi
