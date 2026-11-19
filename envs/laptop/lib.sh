# shellcheck shell=bash
# Helpers for envs/laptop/post-install.sh and its steps. Needs lib/common.sh to be sourced first.

# The user who ran sudo; AUR packages are built as this user, and user groups apply to them.
TARGET_USER=${SUDO_USER:-}
[ "$TARGET_USER" = root ] && TARGET_USER=
# Set by steps that change the kernel cmdline, mkinitcpio or Limine; post-install.sh then runs
# boot_apply once at the end instead of rebuilding the images after every step.
BOOT_DIRTY=/run/myos-boot-dirty
# Kernel cmdline: one limine-entry-tool drop-in per step (KERNEL_CMDLINE[default]+=...).
CMDLINE_DIR=/etc/limine-entry-tool.d
# Top of /boot/limine.conf (timeout, look); written by 10-boot.
LIMINE_HEADER=/etc/myos/limine-header.conf
# Present once 40-secureboot ran: config enrolment on, unsigned fallback binary off.
SECUREBOOT_MARK=/etc/myos/secureboot

# ---- packages ---------------------------------------------------------------------------------
# A step declares its packages in its header, so post-install.sh can install everything in one
# transaction up front (one snap-pac snapshot pair, one initramfs rebuild instead of one per step):
#   # pkgs: firewalld tailscale
#   # aur: limine-snapper-sync

# step_header <file> <key>: the words after "# <key>:" in FILE's header.
step_header() { sed -n "s/^# $2: *//p" "$1" | tr '\n' ' '; }

pkg() { pacman -S --needed --noconfirm "$@"; }

ensure_paru() {
  command -v paru >/dev/null 2>&1 && return
  local tmp
  tmp=$(sudo -u "$TARGET_USER" mktemp -d)
  sudo -u "$TARGET_USER" git clone --depth 1 https://aur.archlinux.org/paru-bin.git "$tmp/paru-bin"
  (cd "$tmp/paru-bin" && sudo -u "$TARGET_USER" makepkg -si --noconfirm)
  rm -rf "$tmp"
}

# AUR packages: built as the target user (makepkg refuses root). --sudoloop keeps sudo alive, so
# a long build (the Limine tools compile Java) doesn't stop to ask for the password again.
aur() {
  local missing=() p
  for p in "$@"; do pacman -Qq "$p" >/dev/null 2>&1 || missing+=("$p"); done
  [ ${#missing[@]} -eq 0 ] && return
  ensure_paru
  sudo -u "$TARGET_USER" paru -S --needed --noconfirm --sudoloop "${missing[@]}"
}

# Install the packages the current step declares (STEP_FILE is set by post-install.sh). After the
# up-front install this finds nothing to do, so no extra pacman transaction runs.
step_packages() {
  local repo aurp
  repo=$(step_header "$STEP_FILE" pkgs)
  aurp=$(step_header "$STEP_FILE" aur)
  # shellcheck disable=SC2086 # word lists from the header
  if [ -n "${repo// /}" ]; then pkg $repo; fi
  # shellcheck disable=SC2086
  if [ -n "${aurp// /}" ]; then aur $aurp; fi
  return 0
}

# ---- files ------------------------------------------------------------------------------------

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

# ---- boot -------------------------------------------------------------------------------------

mark_boot_dirty() { touch "$BOOT_DIRTY"; }

# The systemd initramfs: Plymouth draws the LUKS prompt, sd-encrypt reads /etc/crypttab.initramfs,
# and resume from the swapfile works via the HibernateLocation EFI variable. sd-btrfs-overlayfs
# (from the Limine tools, only once installed) puts a writable overlay over a booted read-only
# snapshot, so a snapshot boots into a working session.
write_mkinitcpio_hooks() {
  local overlay=""
  if [ -f /usr/lib/initcpio/install/sd-btrfs-overlayfs ]; then overlay=" sd-btrfs-overlayfs"; fi
  put /etc/mkinitcpio.conf.d/10-myos.conf <<EOF
# Managed by myLinuxSetup (envs/laptop/lib.sh). Overrides HOOKS from mkinitcpio.conf.
HOOKS=(base systemd plymouth autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems$overlay fsck)
EOF
  if [ "$PUT_CHANGED" = 1 ]; then mark_boot_dirty; fi
  return 0
}

# cmdline <step-name> <params...>: this step's kernel parameters, as a limine-entry-tool drop-in.
cmdline() {
  local name=$1
  shift
  # not a pipe: put must run in this shell to set PUT_CHANGED
  put "$CMDLINE_DIR/myos-$name.conf" <<<"# Managed by myLinuxSetup (envs/laptop step $name)
KERNEL_CMDLINE[default]+=\"$*\""
  if [ "$PUT_CHANGED" = 1 ]; then mark_boot_dirty; fi
  return 0
}

# Remove what archinstall's own Limine install leaves behind once the managed setup works: its
# config next to the fallback binary (EFI/BOOT/limine.conf would win over /boot/limine.conf), the
# plain kernels/initramfs no entry uses any more (limine-mkinitcpio-hook builds UKIs and stops
# updating them), and its pacman hook that copies an unsigned Limine binary on every upgrade.
remove_archinstall_boot() {
  local f
  for f in /boot/EFI/BOOT/limine.conf /etc/pacman.d/hooks/99-limine.hook /boot/vmlinuz-* /boot/initramfs-*.img; do
    if [ -e "$f" ]; then
      rm -f "$f"
      log "removed archinstall's $f"
    fi
  done
}

# Write /etc/default/limine, rebuild initramfs/UKIs and the Limine entries (limine-update), then
# clean up archinstall's leftovers. If the rebuild fails, the previous limine.conf is restored, and
# archinstall's fallback setup is still in place, so the machine stays bootable.
write_default_limine() {
  local enroll=no fallback=yes
  if [ -e "$SECUREBOOT_MARK" ]; then enroll=yes fallback=no; fi
  put /etc/default/limine <<EOF
# Managed by myLinuxSetup (envs/laptop/lib.sh). Kernel parameters: $CMDLINE_DIR/myos-*.conf
TARGET_OS_NAME="Arch Linux"
ESP_PATH="/boot"
ENABLE_UKI=yes
# With Secure Boot (40-secureboot): the config checksum is enrolled into the signed Limine binary
# after every change (limine-update, limine-snapper-sync), and the fallback binary is off, since it
# would be replaced by an unsigned copy on every update.
ENABLE_ENROLL_LIMINE_CONFIG=$enroll
ENABLE_LIMINE_FALLBACK=$fallback
FIND_BOOTLOADERS=no
# The normal kernel first (default), then LTS etc.; without "linux" mkinitcpio's order puts LTS first.
BOOT_ORDER="linux, *, *fallback, Snapshots"
MAX_SNAPSHOT_ENTRIES=8
# limine-snapper-sync: our snapshots are the flat @snapshots subvolume, not nested in @.
ROOT_SNAPSHOTS_PATH="/@snapshots"
EOF
}

boot_apply() {
  local backup=/boot/limine.conf.before-update
  [ -f "$CMDLINE_DIR/myos-10-root.conf" ] || die "no root cmdline drop-in (run step 10-boot first)"
  write_default_limine
  rm -f "$backup"
  if [ -f /boot/limine.conf ]; then cp /boot/limine.conf "$backup"; fi
  # Fresh header + only managed entries. Snapshot entries come back via limine-snapper-sync.
  if [ -f "$LIMINE_HEADER" ]; then cp "$LIMINE_HEADER" /boot/limine.conf; fi
  log "rebuilding initramfs, UKIs and Limine entries"
  if command -v limine-update >/dev/null 2>&1 && limine-update &&
    grep -q "machine-id=$(cat /etc/machine-id)" /boot/limine.conf; then
    rm -f "$backup"
    remove_archinstall_boot
    if command -v limine-snapper-sync >/dev/null 2>&1; then limine-snapper-sync || warn "limine-snapper-sync failed"; fi
  else
    if [ -f "$backup" ]; then
      cp "$backup" /boot/limine.conf
      die "boot update failed; restored the previous /boot/limine.conf"
    fi
    rm -f /boot/limine.conf
    die "boot update failed; archinstall's boot setup (EFI/BOOT) is untouched and still boots"
  fi
}
