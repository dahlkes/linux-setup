# VM test: Phases 1–3 before the real laptop

A dry run of the whole laptop setup in a QEMU/UEFI VM on WSL: install from the Arch ISO, the
post-install steps, the desktop from myLinuxConfig, the Emacs integration and Secure Boot. Nothing
here touches the laptop. If something fails, collect a report (part G) and hand it over.

**Time:** about 2 hours, most of it waiting for package downloads and AUR builds.
**You need:** this WSL machine (KVM works here), about 40 GB free disk, a network connection.
Nothing has to be pushed to GitHub: the three repos are shared into the VM from WSL.

| Part | What | Result |
|---|---|---|
| A | Prepare WSL, get the ISO | |
| B | Install from the ISO (`install.sh`) | |
| C | Layer 1: `post-install.sh`, boot checks | |
| D | Layer 2: myLinuxConfig + Emacs, autologin | |
| E | Desktop checks | |
| F | Secure Boot (separate VM) | |
| G | Report | |

Conventions: `wsl$` = a WSL terminal, `iso#` = the Arch ISO in the VM (root), `vm$` = the
installed system in the VM (your user). Use a **simple test passphrase** for LUKS (it's a throwaway
VM) and type it on a US layout: the VM uses the same console keymap as the laptop.

---

## A. Prepare WSL (once)

```sh
wsl$ sudo pacman -S --needed qemu-desktop edk2-ovmf
wsl$ mkdir -p ~/Downloads && cd ~/Downloads
wsl$ curl -LO https://fastly.mirror.pkgbuild.com/iso/latest/archlinux-x86_64.iso
wsl$ curl -LO https://fastly.mirror.pkgbuild.com/iso/latest/archlinux-x86_64.iso.sig
wsl$ pacman-key -v archlinux-x86_64.iso.sig     # must say "Good signature" from an Arch release key
```

- [x] `pacman-key -v` reports a good signature

The VM gets 4 GiB RAM and 4 CPUs (WSL has 7 GiB). Override with `VM_MEM=6G` / `VM_CPUS=6` in front
of `make vm` if you raised WSL's memory in `.wslconfig`. The VM has 3D graphics (virgl, needed by
niri); if QEMU won't start because of OpenGL, use `VM_GL=0 make vm` (niri then stays black).

## B. Install from the ISO

```sh
wsl$ cd ~/projects/myLinuxSetup && make vm ISO=~/Downloads/archlinux-x86_64.iso
```

A QEMU window opens and boots the ISO. In it:

```sh
iso# mkdir -p /repo && mount -t 9p -o trans=virtio,version=9p2000.L repo /repo
iso# mkdir -p /root/myLinuxSetup && tar -C /repo --exclude=./build -cf - . | tar -C /root/myLinuxSetup -xf -
iso# /root/myLinuxSetup/envs/laptop/install.sh --disk /dev/vda framework13
```

(Not `/mnt`: archinstall mounts the new system there. `build/` holds the VM's own disk, so it is
left out of the copy.)

`install.sh` shows the disk, asks you to type `/dev/vda` to confirm, then asks for the LUKS
passphrase and the password for `stefan` (twice each). archinstall then opens its menu with
everything preset: **don't change the disk layout**, choose *Install*. When it's done, answer *no*
to the chroot question, then `poweroff`.

- [x] archinstall finished without errors
- [x] its summary showed: Limine, LUKS on the second partition, btrfs with 7 subvolumes, zram

## C. Layer 1: post-install

```sh
wsl$ make vm          # no ISO: boots the installed disk
```

- [x] Limine menu appears (archinstall's), then **Plymouth asks for the LUKS passphrase**
- [x] login on the text console as `stefan` works

Bring in the repo and run all automatic steps (15–30 min; the Limine tools are AUR builds):

```sh
vm$ sudo mkdir -p /mnt/repo /mnt/config /mnt/emacs /mnt/out
vm$ for s in repo config emacs; do sudo mount -t 9p -o trans=virtio,version=9p2000.L,ro $s /mnt/$s; done
vm$ sudo mount -t 9p -o trans=virtio,version=9p2000.L out /mnt/out
vm$ mkdir -p ~/projects/myLinuxSetup && tar -C /mnt/repo --exclude=./build -cf - . | tar -C ~/projects/myLinuxSetup -xf -
vm$ cd ~/projects/myLinuxSetup
vm$ sudo envs/laptop/post-install.sh 2>&1 | tee /mnt/out/post-install.log
vm$ sudo reboot
```

The mounts are gone after each reboot; repeat the two `mount` lines when you need the shares.

After the reboot:

- [x] Limine shows **our** menu: 3 s timeout, entries "Arch Linux" (+ LTS, fallbacks), and a
      *Snapshots* submenu
- [x] Plymouth (firmware logo + spinner) asks for the passphrase, no kernel messages
- [x] the system comes up and you can log in

Checks on the console:

```sh
vm$ cat /proc/cmdline                       # root=/dev/mapper/root rootflags=subvol=/@ … quiet splash … nvme.noacpi=1
vm$ ls /boot/EFI/BOOT/limine.conf /boot/vmlinuz-linux 2>&1   # both "No such file" (archinstall leftovers removed)
vm$ swapon --show                           # /dev/zram0 (prio 100) and /swap/swapfile (prio 0)
vm$ sudo snapper -c root list && snapper -c home list
vm$ sudo firewall-cmd --get-default-zone    # public
vm$ systemctl --failed
```

- [x] all of the above as described, `systemctl --failed` shows 0 units

**Snapshot boot** (the `sd-btrfs-overlayfs` fix):

```sh
vm$ sudo pacman -S cowsay                   # snap-pac takes a pre/post snapshot
vm$ sudo reboot
```

- [ ] the Limine *Snapshots* submenu lists the new snapshots; boot the newest "pre" one
- [ ] it boots to a login; `touch ~/x && echo writable` works (a read-only root would fail here)
- [ ] reboot into the normal entry afterwards

**Hibernate:**

```sh
vm$ echo "before hibernate" > ~/hib.txt; sudo systemctl hibernate
```

- [ ] the VM powers off by itself; start it again with `make vm`
- [ ] after the passphrase the session continues where it was (not a fresh login)

## D. Layer 2: myLinuxConfig, Emacs, autologin

The bootstrap would clone the private config over SSH; in the VM it comes from the share. The
encrypted files (npm/pip tokens) need your GPG key, which stays out of the VM, so they're skipped.
Mount the shares again first (part C), then (20–40 min, many packages):

```sh
vm$ sudo pacman -S --needed git chezmoi
vm$ chezmoi init --promptChoice "Machine type=laptop" --promptBool "Set up mail=false" \
      --promptString "Emacs repo URL=file:///mnt/emacs" file:///mnt/config
vm$ chezmoi apply --keep-going --exclude=encrypted 2>&1 | tee /mnt/out/chezmoi.log
vm$ sudo ~/projects/myLinuxSetup/envs/laptop/post-install.sh session framework
vm$ sudo reboot
```

Press Enter at the two e-mail prompts (defaults). The first Emacs start downloads and builds all
its packages, so give the Emacs service a few minutes after the first login.

- [ ] after the passphrase, **niri starts without a login** (greetd autologin), bar at the top
- [ ] the wallpaper is a solid charcoal (Flexoki dark, no wallpaper images yet)

## E. Desktop checks

Windows keeps `Super` (and `Alt+Space`, `Alt+Tab`, …) for itself, so in the VM **Caps Lock acts as
`Super`**: wherever this list says `Super`, press `Caps Lock`. Set it once, from a text console
(`Ctrl+Alt+F2`, log in), then `niri validate`:

```sh
vm$ cat > ~/.config/niri/local.kdl <<'EOF'
input {
    keyboard {
        xkb {
            layout "us"
            variant "intl"
            options "caps:super"
        }
    }
}
EOF
vm$ echo LIBGL_ALWAYS_SOFTWARE=1 > ~/.config/environment.d/90-vm.conf
vm$ sudo reboot
```

The second file is for ghostty: the VM's virgl OpenGL is older than the 4.3 it needs, so it closes
right after opening; software rendering works. Both files are VM-only and not managed by chezmoi.

**Config and services**

```sh
vm$ niri validate
vm$ systemctl --user --failed
vm$ systemctl --user is-active waybar swaync hypridle darkman os-wallpaper os-elephant os-walker os-osd emacs
```

- [ ] `niri validate` reports the config as valid
- [ ] no failed user units, all listed services `active`

**Keys** (the cheatsheet `Super+Shift+/` lists them all)

- [ ] `Super+Space` opens walker; `=2+2` calculates; `Esc` closes
- [ ] `Super+Alt+Space` opens the OS menu; Esc in a submenu (Style, Power profile) does nothing
- [ ] `Super+Esc` opens the power menu
- [ ] **power button**: QEMU menu *Machine → Power Down* (ACPI power key) opens the power menu
      instead of suspending
- [ ] `Super+E` opens Emacs; `Super+A` opens the assistant dropdown (Claude Code asks to log in;
      `Super+A` again goes back)
- [ ] `Print` lets you select a region and opens satty
- [ ] `swayosd-client --output-volume raise` shows the volume pop-up (the VM has no media keys)

**Theme: one palette everywhere**

```sh
vm$ os-theme set nord light
vm$ os-theme toggle
vm$ darkman set light && darkman set dark     # the sunrise/sunset path (fixed in the review)
```

- [ ] each switch changes window borders, bar, terminal, notifications and Emacs within ~1 s
- [ ] after `darkman set …` the bar and terminal follow too (they didn't before the fix)
- [ ] in Emacs `SPC t T` switches Emacs **and** the desktop; `SPC t y` → catppuccin likewise

**Org from anywhere** (Emacs needs its packages built, see D)

- [ ] `Super+C` → `t` → type → `C-c C-c`: the small frame closes, the TODO is in the inbox
- [ ] `Super+C` → `t` → type → `C-c C-w` (refile): the target prompt appears **in the capture frame**,
      and the frame closes after choosing (or after `C-g`)
- [ ] `Super+C` → `t` → type → close the frame with `Super+Q`: no half TODO stays in the inbox
- [ ] clock in on a task in Emacs: the bar shows it with the time; clock out: it disappears

**Health**

```sh
vm$ os-doctor
```

- [ ] only expected warnings (no backup yet, os-update never ran); no sudo errors piling up in the
      journal (`journalctl -b -p err | grep -c sudo` stays 0 over time)

## F. Secure Boot (separate, throwaway VM)

A second VM with Secure Boot firmware in Setup Mode; the first VM stays as it is.

```sh
wsl$ make vm ISO=~/Downloads/archlinux-x86_64.iso SECUREBOOT=1
```

Repeat **B** and the first block of **C** (install, then `post-install.sh`, reboot), but **every
`make vm` gets `SECUREBOOT=1`**: a plain `make vm` (as written in C) boots the first VM's disk.

```sh
wsl$ make vm SECUREBOOT=1      # after the install: boots the Secure Boot VM's disk
```

Then:

```sh
vm$ sudo envs/laptop/post-install.sh secureboot 2>&1 | tee /mnt/out/secureboot.log
vm$ sudo reboot
```

- [ ] the step ends with "now enable Secure Boot" and no "not signed" error
- [ ] after the reboot it boots normally; `sudo sbctl status` shows *Secure Boot: enabled*
      (OVMF turns it on when the keys are enrolled; otherwise enable it in the firmware menu: Esc
      at boot → Device Manager → Secure Boot Configuration)
- [ ] `ls /boot/EFI/BOOT/BOOTX64.EFI` → no such file (fallback removed)
- [ ] `sudo pacman -S cowsay` again, reboot, boot a **snapshot** entry: still boots (the checksum was
      re-enrolled after limine-snapper-sync changed the config)

Optional, destructive (this VM only): proves the config is protected.

```sh
vm$ echo "# tampered" | sudo tee -a /boot/limine.conf && sudo reboot
```

- [ ] Limine refuses to boot (checksum mismatch). Delete this VM afterwards:
      `rm -r ~/projects/myLinuxSetup/build/vm-secureboot`

## G. Report

At the end of C, D, E or F (or whenever something fails), with the `out` share mounted:

```sh
vm$ ~/projects/myLinuxSetup/envs/laptop/vm-report.sh after-E
```

It collects boot config, mounts, snapshots, services, firewall, Secure Boot state, `niri validate`
and the error journal into `build/vm-out/<date>-after-E.txt` on WSL, next to the `tee` logs from
the steps. Hand those files over, together with this checklist's ticks and anything that looked
wrong (a photo of the screen is fine for boot-time problems).

## Not testable in the VM

Fingerprint, battery drain (`mem_sleep_default=s2idle`), the Framework keys and sensors, Wi-Fi MAC
randomization (the VM has wired networking), KDE Connect, the NAS mounts. Those are checked on the
laptop itself (concept doc, *Verification → Hardware*).
