#!/usr/bin/env bash
# Test the laptop install in a QEMU/OVMF (UEFI) VM before touching real hardware.
# Step-by-step guide: docs/vm-test.md
#
# Usage: envs/laptop/vm.sh [--iso archlinux.iso] [--reset] [--secureboot]
#   --iso         boot the Arch ISO (first run); without it the VM boots from its disk
#   --reset       delete the VM disk and UEFI variables first
#   --secureboot  a separate VM (own disk) with Secure Boot firmware in Setup Mode, for 40-secureboot
# Env: VM_MEM (default 4G), VM_CPUS (default 4), VM_GL=0 (no 3D), VM_KVM=0 (pure emulation, slow)
#
# Shared read-only into the VM (9p): this repo as "repo", ../myLinuxConfig as "config" and
# ~/.config/emacs as "emacs" (if present), so uncommitted changes can be tested and the private
# config needs no key inside the VM. Writable: build/vm-out as "out", for envs/laptop/vm-report.sh.
# The serial console (the kernel's console=uart) goes to build/vm-out/serial-<date>.log, one file per
# start, so crashes before the journal is on disk (resume, early boot) can still be read.
#   mkdir -p /mnt/repo && mount -t 9p -o trans=virtio,version=9p2000.L repo /mnt/repo
# Needs: qemu-desktop (or qemu-full), edk2-ovmf. Uses KVM when /dev/kvm is usable.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/../.." && pwd)
# shellcheck source=lib/common.sh
. "$repo/lib/common.sh"

iso=
reset=false
secureboot=false
while [ $# -gt 0 ]; do
  case $1 in
    --iso)
      iso=${2:?--iso needs a path}
      shift
      ;;
    --reset) reset=true ;;
    --secureboot) secureboot=true ;;
    -h | --help)
      sed -n '2,15s/^# \{0,1\}//p' "$0"
      exit 0
      ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done

require_cmd qemu-system-x86_64 qemu-img
ovmf=/usr/share/edk2/x64
code=$ovmf/OVMF_CODE.4m.fd
dir=$repo/build/vm
machine=q35
extra=()
if $secureboot; then
  # The secboot firmware with empty key stores = Setup Mode, as 40-secureboot expects.
  code=$ovmf/OVMF_CODE.secboot.4m.fd
  dir=$repo/build/vm-secureboot
  machine=q35,smm=on
  extra=(-global "driver=cfi.pflash01,property=secure,value=on")
fi
vars_template=$ovmf/OVMF_VARS.4m.fd
[ -f "$code" ] || die "OVMF not found ($code): install edk2-ovmf"

disk=$dir/disk.qcow2
vars=$dir/OVMF_VARS.fd
if $reset; then rm -f "$disk" "$vars"; fi
mkdir -p "$dir"
[ -f "$disk" ] || qemu-img create -f qcow2 "$disk" 64G >/dev/null
[ -f "$vars" ] || cp "$vars_template" "$vars"

accel=(-accel tcg)
if [ "${VM_KVM:-1}" != 0 ] && [ -r /dev/kvm ] && [ -w /dev/kvm ]; then accel=(-accel kvm -cpu host); fi

# 3D for the guest (virgl): niri renders with OpenGL and shows nothing on a plain virtio-vga.
# VM_GL=0 falls back to the plain card if the host's OpenGL doesn't work with QEMU.
display=(-device virtio-vga-gl -display "gtk,gl=on")
if [ "${VM_GL:-1}" = 0 ]; then display=(-device virtio-vga -display default); fi

args=(
  "${accel[@]}" -machine "$machine" -smp "${VM_CPUS:-4}" -m "${VM_MEM:-4G}"
  "${extra[@]}"
  -drive "if=pflash,format=raw,readonly=on,file=$code"
  -drive "if=pflash,format=raw,file=$vars"
  -drive "file=$disk,if=none,id=hd,format=qcow2,discard=unmap"
  -device "virtio-blk-pci,drive=hd,bootindex=1"
  -nic "user,model=virtio-net-pci"
  "${display[@]}"
  -device qemu-xhci -device usb-tablet
  -virtfs "local,path=$repo,mount_tag=repo,security_model=none,readonly=on"
)
config=$(cd "$repo/.." && pwd)/myLinuxConfig
if [ -d "$config/.git" ]; then
  args+=(-virtfs "local,path=$config,mount_tag=config,security_model=none,readonly=on")
fi
mkdir -p "$repo/build/vm-out"
args+=(-virtfs "local,path=$repo/build/vm-out,mount_tag=out,security_model=none")
args+=(-serial "file:$repo/build/vm-out/serial-$(date +%Y%m%d-%H%M%S).log")
if [ -d "$HOME/.config/emacs/.git" ]; then
  args+=(-virtfs "local,path=$HOME/.config/emacs,mount_tag=emacs,security_model=none,readonly=on")
fi
if [ -n "$iso" ]; then
  [ -f "$iso" ] || die "no such ISO: $iso"
  # bootindex, not -boot order=d: OVMF ignores that once the installed system has a boot entry.
  args+=(-drive "file=$iso,if=none,id=cd,media=cdrom,readonly=on" -device "ide-cd,drive=cd,bootindex=0")
fi

log "VM disk: $disk$($secureboot && echo ' (Secure Boot, Setup Mode)')"
exec qemu-system-x86_64 "${args[@]}"
