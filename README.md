# myLinuxSetup

Provisioning for my Linux machines: from bare metal / Windows / an empty SD card to a booted system that
then hands over to [myLinuxConfig](https://github.com/CHANGE_ME/myLinuxConfig) (chezmoi, private) for
packages and dotfiles. This repo is public and contains no secrets.

| Environment | Host file          | OS                          | How you get it                         | Status  |
|-------------|--------------------|-----------------------------|----------------------------------------|---------|
| `wsl`       | –                  | Arch Linux (WSL2)           | `.wsl` image from GitHub Releases      | planned |
| `laptop`    | `hosts/framework13` | Arch + niri, LUKS + btrfs + snapper + Limine | Arch ISO + `envs/laptop/install.sh` | in progress |
| `pi-kiosk`  | `hosts/pi2b-kiosk` | Raspberry Pi OS Lite 32-bit | `make pi HOST=pi2b-kiosk DEV=/dev/sdX` | planned |
| `pi-server` | `hosts/pi1-server` | Raspberry Pi OS Lite 32-bit | `make pi HOST=pi1-server DEV=/dev/sdX` | planned |

## Layers

| Layer       | Repo          | Owns                                                                  |
|-------------|---------------|-----------------------------------------------------------------------|
| 0 Provision | myLinuxSetup  | disk, LUKS, bootloader, base OS, hostname, user, locale               |
| 1 System    | myLinuxSetup  | `/etc`, system services (snapper, sshd, tailscaled, kiosk, wsl.conf)  |
| 2 User      | myLinuxConfig | package layers, dotfiles, user services, secrets                      |

Stage 2 on every machine is `lib/bootstrap.sh <machine>`. It installs git + chezmoi and runs
`chezmoi init --apply` against myLinuxConfig with the machine type preselected:

```sh
GITHUB_USER=<you> GPG_KEY=<key-id> bash <(curl -fsSL https://raw.githubusercontent.com/<you>/myLinuxSetup/main/lib/bootstrap.sh) laptop
```

## Extending

- **New software** → a layer in myLinuxConfig `home/.chezmoidata/packages.yaml`. Nothing changes here.
- **New machine of an existing kind** → `hosts/<name>.env`.
- **New kind of environment** → `envs/<env>/` + a new `machine` value in myLinuxConfig and in
  `MACHINES` in `lib/bootstrap.sh`.

## Documentation

- [`docs/README.md`](docs/README.md): index of all docs and the current progress
- [`docs/roadmap.md`](docs/roadmap.md): overall design and implementation order
- [`docs/laptop-concept.md`](docs/laptop-concept.md): the laptop design (Arch + niri, NAS, phone, agent)

## Development

```sh
make lint             # shellcheck (+ shfmt)
make test-bootstrap   # dry-run bootstrap for every machine type
```
