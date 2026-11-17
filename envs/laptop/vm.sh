#!/usr/bin/env bash
# Test the laptop install in a QEMU/OVMF (UEFI) VM before touching real hardware.
#
# Usage: envs/laptop/vm.sh [--iso archlinux.iso] [--reset]
#   --iso    boot the Arch ISO (first run); without it the VM boots from its disk
#   --reset  delete the VM disk and UEFI variables first
#
# The repo is shared read-only into the VM, so uncommitted changes can be tested. On the ISO:
#   mkdir /repo && mount -t 9p -o trans=virtio,version=9p2000.L repo /repo
#   cp -r /repo ~/myLinuxSetup && ~/myLinuxSetup/envs/laptop/install.sh --disk /dev/vda framework13
# Needs: qemu-full (or qemu-desktop), edk2-ovmf. Uses KVM when /dev/kvm is available.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/../.." && pwd)
# shellcheck source=lib/common.sh
. "$repo/lib/common.sh"

iso=
reset=false
while [ $# -gt 0 ]; do
  case $1 in
    --iso)
      iso=${2:?--iso needs a path}
      shift
      ;;
    --reset) reset=true ;;
    -h | --help)
      sed -n '2,11s/^# \{0,1\}//p' "$0"
      exit 0
      ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done

require_cmd qemu-system-x86_64 qemu-img
code=/usr/share/edk2/x64/OVMF_CODE.4m.fd
vars_template=/usr/share/edk2/x64/OVMF_VARS.4m.fd
[ -f "$code" ] || die "OVMF not found ($code): install edk2-ovmf"

dir=$repo/build/vm
disk=$dir/disk.qcow2
vars=$dir/OVMF_VARS.fd
if $reset; then rm -f "$disk" "$vars"; fi
mkdir -p "$dir"
[ -f "$disk" ] || qemu-img create -f qcow2 "$disk" 64G >/dev/null
[ -f "$vars" ] || cp "$vars_template" "$vars"

accel=(-accel tcg)
if [ -w /dev/kvm ]; then accel=(-accel kvm -cpu host); fi

args=(
  "${accel[@]}" -machine q35 -smp 4 -m 6G
  -drive "if=pflash,format=raw,readonly=on,file=$code"
  -drive "if=pflash,format=raw,file=$vars"
  -drive "file=$disk,if=virtio,format=qcow2,discard=unmap"
  -nic "user,model=virtio-net-pci"
  -device virtio-vga -display default
  -device qemu-xhci -device usb-tablet
  -virtfs "local,path=$repo,mount_tag=repo,security_model=none,readonly=on"
)
if [ -n "$iso" ]; then
  [ -f "$iso" ] || die "no such ISO: $iso"
  args+=(-cdrom "$iso" -boot order=d)
fi

log "VM disk: $disk"
exec qemu-system-x86_64 "${args[@]}"
