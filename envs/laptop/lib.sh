# shellcheck shell=bash
# Helpers for envs/laptop/post-install.sh and its steps. Needs lib/common.sh to be sourced first.

# The user who ran sudo; AUR packages are built as this user, and user groups apply to them.
TARGET_USER=${SUDO_USER:-}
[ "$TARGET_USER" = root ] && TARGET_USER=
# Set by steps that change the kernel cmdline, mkinitcpio or Limine; post-install.sh then runs
# boot_apply once at the end instead of rebuilding the images after every step.
BOOT_DIRTY=/run/myos-boot-dirty
# Kernel cmdline fragments, one file per step, joined in order by boot_apply.
CMDLINE_DIR=/etc/myos/cmdline.d
# Top of /boot/limine.conf (timeout, look); written by 10-boot and 30-boot-look.
LIMINE_HEADER=/etc/myos/limine-header.conf

pkg() { pacman -S --needed --noconfirm "$@"; }

ensure_paru() {
  command -v paru >/dev/null 2>&1 && return
  local tmp
  tmp=$(sudo -u "$TARGET_USER" mktemp -d)
  sudo -u "$TARGET_USER" git clone --depth 1 https://aur.archlinux.org/paru-bin.git "$tmp/paru-bin"
  (cd "$tmp/paru-bin" && sudo -u "$TARGET_USER" makepkg -si --noconfirm)
  rm -rf "$tmp"
}

# AUR packages: built as the target user (makepkg refuses root); paru asks for sudo to install.
aur() {
  local missing=() p
  for p in "$@"; do pacman -Qq "$p" >/dev/null 2>&1 || missing+=("$p"); done
  [ ${#missing[@]} -eq 0 ] && return
  ensure_paru
  sudo -u "$TARGET_USER" paru -S --needed --noconfirm "${missing[@]}"
}

# put <path> [mode] < content
# Writes the file only if the content differs. Sets PUT_CHANGED=1 when it wrote, else 0.
PUT_CHANGED=0
put() {
  local path=$1 mode=${2:-644} tmp
  tmp=$(mktemp)
  cat >"$tmp"
  if [ -f "$path" ] && cmp -s "$tmp" "$path"; then
    PUT_CHANGED=0
    rm -f "$tmp"
    return 0
  fi
  install -D -m "$mode" "$tmp" "$path"
  rm -f "$tmp"
  PUT_CHANGED=1
  log "wrote $path"
}

# Replace (or append) the block between "# BEGIN myos <name>" and "# END myos <name>" in a file.
put_block() { # <file> <name> < content
  local file=$1 name=$2 block tmp
  block=$(cat)
  tmp=$(mktemp)
  if [ -f "$file" ]; then
    awk -v b="# BEGIN myos $name" -v e="# END myos $name" '
      $0 == b {skip = 1; next}
      $0 == e {skip = 0; next}
      !skip' "$file" >"$tmp"
  fi
  printf '%s\n%s\n%s\n' "# BEGIN myos $name" "$block" "# END myos $name" >>"$tmp"
  if [ -f "$file" ] && cmp -s "$tmp" "$file"; then
    PUT_CHANGED=0
  else
    cat "$tmp" >"$file"
    PUT_CHANGED=1
    log "updated block '$name' in $file"
  fi
  rm -f "$tmp"
}

enable_now() { systemctl enable --now "$@"; }

mark_boot_dirty() { touch "$BOOT_DIRTY"; }

# cmdline <step-name> <params...>: set this step's kernel cmdline fragment.
cmdline() {
  local name=$1
  shift
  put "$CMDLINE_DIR/$name.conf" <<<"$*" # not a pipe: put must run in this shell to set PUT_CHANGED
  [ "$PUT_CHANGED" = 1 ] && mark_boot_dirty
  return 0
}

# Regenerate /etc/default/limine from the cmdline fragments, then rebuild initramfs/UKIs and the
# Limine entries. Restores the previous limine.conf if the update fails or leaves no boot entry.
boot_apply() {
  local params backup=/boot/limine.conf.before-update
  params=$(cat "$CMDLINE_DIR"/*.conf 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g; s/ $//')
  [ -n "$params" ] || die "no kernel cmdline fragments in $CMDLINE_DIR"
  put /etc/default/limine <<EOF
# Managed by myLinuxSetup (envs/laptop). Change the fragments in $CMDLINE_DIR instead.
TARGET_OS_NAME="Arch Linux"
ESP_PATH="/boot"
KERNEL_CMDLINE[default]="$params"
ENABLE_UKI=yes
ENABLE_LIMINE_FALLBACK=yes
FIND_BOOTLOADERS=yes
BOOT_ORDER="*, *fallback, Snapshots"
MAX_SNAPSHOT_ENTRIES=8
EOF
  cp /boot/limine.conf "$backup"
  [ -f /boot/limine.conf.archinstall ] || cp /boot/limine.conf /boot/limine.conf.archinstall
  # Fresh header + only managed entries. Snapshot entries come back via limine-snapper-sync.
  if [ -f "$LIMINE_HEADER" ]; then cp "$LIMINE_HEADER" /boot/limine.conf; fi
  log "rebuilding initramfs, UKIs and Limine entries"
  if command -v limine-update >/dev/null 2>&1 && limine-update &&
    grep -qE '^\s*(protocol|path|image_path):' /boot/limine.conf; then
    rm -f "$backup"
    if command -v limine-snapper-sync >/dev/null 2>&1; then limine-snapper-sync || warn "limine-snapper-sync failed"; fi
  else
    cp "$backup" /boot/limine.conf
    die "boot update failed; restored the previous /boot/limine.conf (copy at $backup)"
  fi
}
