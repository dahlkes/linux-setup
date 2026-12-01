# envs/laptop – Arch on the Framework 13

Layers 0–1 for the laptop: disk, LUKS, bootloader, `/etc` and system services. The design and the
reasons behind it are in [`docs/laptop-concept.md`](../../docs/laptop-concept.md).

| File | Purpose |
|---|---|
| `archinstall.json` | archinstall template: Limine + Plymouth, `linux` + `linux-lts`, NetworkManager/iwd, pipewire, zram. No disk, no credentials. |
| `render-config.py` | Fills in the disk layout for the real disk and checks it against archinstall's rules. |
| `install.sh` | Runs on the Arch ISO: picks the disk, asks for the passphrases, renders the config, runs archinstall. |
| `post-install.sh` | Runs on the installed system: the idempotent steps in `steps/`. |
| `lib.sh` | Helpers for the steps (`pkg`, `aur`, `put`, `put_block`, `cmdline`, `boot_apply`). |
| `vm.sh` | QEMU/OVMF test VM (`make vm`). |

## Disk layout

```
ESP   2 GiB   FAT32  /boot      Limine, UKIs, snapshot kernels
LUKS2 rest    btrfs (compress=zstd:1, noatime)
  @ /   @home /home   @snapshots /.snapshots   @home_snaps /home/.snapshots
  @var_log /var/log   @pkg /var/cache/pacman/pkg   @swap /swap (hibernate swapfile)
zram for everyday swapping
```

Why `install.sh` instead of `archinstall --config-url`: archinstall needs exact partition sizes for
the actual disk, and it silently installs **without** encryption if the config has no LUKS password.
The script measures the disk and passes the passphrases through a credentials file that only exists
in the ISO's RAM and is shredded afterwards.

## Install

1. **Phase 0 first** (concept doc): backup on an external disk (no NAS yet), BIOS and fingerprint
   firmware updated.
2. Boot the Arch ISO (UEFI). Connect: `iwctl station wlan0 connect <SSID>`.
3. Get the repo and run the installer:
   ```sh
   pacman -Sy --noconfirm git
   git clone https://github.com/dahlkes/linux-setup myLinuxSetup && cd myLinuxSetup
   envs/laptop/install.sh framework13          # --disk /dev/nvme0n1 to skip the disk question
   ```
   archinstall opens its menu with everything preset; review and choose *Install*. The repo is
   cloned to `~/projects/myLinuxSetup` on the new system.
4. Reboot, enter the LUKS passphrase, log in on the TTY.
5. Layer 1, then layer 2, then the session:
   ```sh
   cd ~/projects/myLinuxSetup
   sudo envs/laptop/post-install.sh            # all automatic steps
   GPG_KEY=<key-id> lib/bootstrap.sh laptop # myLinuxConfig: packages, niri, dotfiles
   sudo envs/laptop/post-install.sh session framework  # autologin into niri, hyprlock PAM
   sudo tailscale up --operator=$USER
   ```
6. Secure Boot (optional, last): erase the keys in the BIOS (Setup Mode), then
   `sudo envs/laptop/post-install.sh secureboot`, enable Secure Boot, check `sbctl status`.

## Steps

`envs/laptop/post-install.sh --list` shows them. Run one or more by name: `sudo
envs/laptop/post-install.sh snapper hibernate`. Every step can be re-run safely.

| Step | What it does |
|---|---|
| `05-base` | `en_US.UTF-8` with German formats, pacman color |
| `10-boot` | systemd initramfs with `sd-encrypt` + Plymouth (+ `sd-btrfs-overlayfs`, so snapshots boot writable), LUKS via `/etc/crypttab.initramfs`, `limine-mkinitcpio-hook` builds UKIs and the Limine entries; archinstall's own Limine files are removed once that works |
| `15-snapper` | snapper configs `root` (pre/post via snap-pac) and `home` (hourly, 7 days), bootable snapshots via `limine-snapper-sync` |
| `20-hibernate` | swapfile (RAM + 1 GiB) on `@swap`, lid (battery and AC) → suspend-then-hibernate after 90 min, hibernate at 4 % battery (UPower), power key → niri menu |
| `30-boot-look` | silent boot behind Plymouth |
| `35-framework` | `nvme.noacpi=1`, `mem_sleep_default` from the host file, fprintd, power profiles, sensors, `framework_tool` |
| `40-secureboot` | *manual*: sbctl keys (with Microsoft's), Limine config checksum enrolled after every change, Limine and UKIs signed, unsigned fallback binary removed |
| `50-network-security` | firewalld zones (public closed; home/tailnet allow KDE Connect + Syncthing), Tailscale, a random MAC per network (iwd), sysctl hardening, no sshd, persistent journal |
| `60-session` | greetd: autologin into niri, tuigreet as fallback |
| `65-printing` | CUPS (socket-activated) + hplip, Avahi browse-only (publishing off) and `mdns_minimal` for driverless network printers |
| `70-nas` | NFSv4.1 automounts `/mnt/nas/<share>` over Tailscale (`hard`: the shares are writable) |
| `80-phone-system` | v4l2loopback ("Phone Camera" at `/dev/video10`), adb access |
| `90-maintenance` | fstrim, monthly btrfs scrub, paccache, reflector, fwupd refresh, systemd-oomd |

Conventions:
- Files the steps write start with `Managed by myLinuxSetup`.
- A step declares its packages in its header (`# pkgs:`, `# aur:`). `post-install.sh` installs the
  repo packages of all selected steps in one transaction up front (one snapshot pair, one rebuild).
- Kernel parameters are limine-entry-tool drop-ins, one per step:
  `/etc/limine-entry-tool.d/myos-<step>.conf` with `KERNEL_CMDLINE[default]+=…`.
- `/etc/default/limine` is written by `lib.sh` (UKIs, snapshot path, Secure Boot switches).
  `boot_apply` rebuilds once at the end of a run. If the rebuild fails or is interrupted (Ctrl-C), the
  previous `limine.conf` is restored (and enrolled again with Secure Boot), and before the first
  successful rebuild archinstall's setup (`EFI/BOOT/`) is still there. The "rebuild needed" flag
  (`/var/lib/myos/boot-dirty`) survives a failed run, so the next run still rebuilds.

## Testing

- `make test` – lint, bootstrap dry-run, archinstall template + rendering for a 512n and a 4Kn disk.
- The full VM test with checklists is [`docs/vm-test.md`](../../docs/vm-test.md); `vm-report.sh`
  collects the results.
- `make vm ISO=~/Downloads/archlinux-x86_64.iso` – boots the ISO in a UEFI VM with a 64 GiB disk.
  The repo is shared into the VM, so local changes can be tested before they are pushed:
  ```sh
  mkdir /repo && mount -t 9p -o trans=virtio,version=9p2000.L repo /repo
  mkdir -p ~/myLinuxSetup && tar -C /repo --exclude=./build -cf - . | tar -C ~/myLinuxSetup -xf -
  ~/myLinuxSetup/envs/laptop/install.sh --disk /dev/vda framework13
  ```
  After the install: `make vm` (no ISO) boots the disk. Check the list in the concept doc
  (*Verification → VM*): LUKS prompt behind Plymouth, `snapper list`, snapshot entries in Limine,
  `systemctl hibernate` resumes.

## Recovery

Boot the Arch ISO (with Secure Boot on, switch it off in the firmware first: the ISO isn't signed
with our keys), then:

```sh
cryptsetup open /dev/nvme0n1p2 root
mount -o subvol=@ /dev/mapper/root /mnt && mount /dev/nvme0n1p1 /mnt/boot
arch-chroot /mnt
limine-update             # rebuild UKIs and /boot/limine.conf from /etc/default/limine
limine-install            # firmware boot entry lost (e.g. after a BIOS update)
```

If the power went out during `boot_apply`, `/boot/limine.conf` may hold only the header (no
entries). The previous one is in `/boot/limine.conf.before-update`; `limine-update` above rebuilds it
anyway.

With Secure Boot, `limine-update` also enrolls the new config checksum and signs Limine again
(`sbctl verify` checks it), so it is also the fix when Limine refuses to boot with a checksum
mismatch (a changed `/boot/limine.conf`). Switch Secure Boot back on afterwards.

A broken update is usually easier: pick a snapshot in the Limine menu, boot it, then make it
permanent with `sudo limine-snapper-restore`. (`snapper rollback` does not apply here: the cmdline
mounts `subvol=/@` explicitly instead of using the default subvolume.) Single files come back with
`snapper -c root undochange` or by copying them out of `/.snapshots/<n>/snapshot/`.
