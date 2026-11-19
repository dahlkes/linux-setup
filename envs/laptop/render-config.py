#!/usr/bin/env python3
"""Render the archinstall config for one disk from envs/laptop/archinstall.json.

archinstall needs exact partition sizes for the real disk, and it silently drops LUKS when the
credentials have no encryption password. So install.sh measures the disk and calls this script,
which fills in the disk layout, host settings and (optionally) the credentials file, then checks the
layout against the same rules archinstall enforces.

Secrets come from the environment (LUKS_PASSWORD, USER_PASSWORD), never from argv.
Run with `python3 -I`.
"""

import argparse
import json
import os
import shlex
import sys
import uuid
from pathlib import Path

MIB = 1024**2
GIB = 1024**3

# Flat btrfs layout. @swap only holds the hibernate swapfile (created by post-install).
SUBVOLUMES = [
    ("@", "/"),
    ("@home", "/home"),
    ("@snapshots", "/.snapshots"),
    ("@home_snaps", "/home/.snapshots"),
    ("@var_log", "/var/log"),
    ("@pkg", "/var/cache/pacman/pkg"),
    ("@swap", "/swap"),
]
BTRFS_MOUNT_OPTIONS = ["compress=zstd:1", "noatime"]


def size(value: int, sector: int) -> dict:
    return {"value": value, "unit": "B", "sector_size": {"value": sector, "unit": "B"}}


def partition(start: int, length: int, sector: int, **kw) -> dict:
    part = {
        "obj_id": str(uuid.uuid4()),
        "status": "create",
        "type": "primary",
        "start": size(start, sector),
        "size": size(length, sector),
        "fs_type": None,
        "mountpoint": None,
        "mount_options": [],
        "flags": [],
        "btrfs": [],
        "dev_path": None,
    }
    part.update(kw)
    return part


def disk_layout(disk: str, disk_bytes: int, sector: int, esp_gib: int) -> dict:
    esp_start = MIB
    esp_len = esp_gib * GIB
    root_start = esp_start + esp_len
    # archinstall: the last partition must end before total - 1 MiB (backup GPT), aligned to 1 MiB.
    usable_end = (disk_bytes - MIB) // MIB * MIB
    root_len = usable_end - root_start
    if root_len < 20 * GIB:
        sys.exit(f"error: {disk} is too small ({disk_bytes // GIB} GiB)")

    esp = partition(esp_start, esp_len, sector, fs_type="fat32", mountpoint="/boot", flags=["boot", "esp"])
    root = partition(
        root_start,
        root_len,
        sector,
        fs_type="btrfs",
        mount_options=BTRFS_MOUNT_OPTIONS,
        btrfs=[{"name": n, "mountpoint": m} for n, m in SUBVOLUMES],
    )
    return {
        "config_type": "manual_partitioning",
        "device_modifications": [{"device": disk, "wipe": True, "partitions": [esp, root]}],
        "disk_encryption": {"encryption_type": "luks", "partitions": [root["obj_id"]], "lvm_volumes": []},
    }


def check(cfg: dict, disk_bytes: int) -> None:
    """Mirror archinstall's DiskLayoutConfiguration.parse_arg checks, so errors show up before install."""
    errors = []
    dc = cfg["disk_config"]
    parts = dc["device_modifications"][0]["partitions"]
    ids = {p["obj_id"] for p in parts}

    def b(s: dict) -> int:
        assert s["unit"] == "B", s
        return s["value"]

    if b(parts[0]["start"]) < MIB:
        errors.append("first partition must start at no less than 1 MiB")
    for p in parts:
        if b(p["start"]) % MIB or b(p["size"]) % MIB:
            errors.append(f"partition {p['obj_id']} is misaligned")
    for prev, cur in zip(parts, parts[1:]):
        if b(cur["start"]) < b(prev["start"]) + b(prev["size"]):
            errors.append("partitions overlap")
    last = parts[-1]
    if b(last["start"]) + b(last["size"]) > disk_bytes - MIB:
        errors.append("partition overlaps backup GPT header")
    if not set(dc["disk_encryption"]["partitions"]) <= ids:
        errors.append("disk_encryption references an unknown partition")
    if not any(s["mountpoint"] == "/" for p in parts for s in p["btrfs"]):
        errors.append("no btrfs subvolume mounted at /")
    if cfg["bootloader_config"]["bootloader"] not in {"Limine", "Systemd-boot", "Grub", "Efistub", "Refind"}:
        errors.append("unknown bootloader")
    if errors:
        sys.exit("error: invalid disk layout:\n  " + "\n  ".join(errors))


def main() -> None:
    ap = argparse.ArgumentParser(description="Render the archinstall config for one disk.")
    ap.add_argument("--template", required=True, type=Path)
    ap.add_argument("--out-dir", required=True, type=Path)
    ap.add_argument("--disk", required=True)
    ap.add_argument("--disk-bytes", required=True, type=int)
    ap.add_argument("--sector-size", required=True, type=int)
    ap.add_argument("--esp-gib", type=int, default=2)
    ap.add_argument("--hostname", required=True)
    ap.add_argument("--username", required=True)
    ap.add_argument("--timezone", required=True)
    ap.add_argument("--lang", required=True)
    ap.add_argument("--keymap", required=True)
    ap.add_argument("--repo-url", default="", help="cloned to ~/projects/myLinuxSetup on the new system")
    ap.add_argument("--no-creds", action="store_true", help="do not write the credentials file (dry run)")
    a = ap.parse_args()

    cfg = json.loads(a.template.read_text())
    cfg["disk_config"] = disk_layout(a.disk, a.disk_bytes, a.sector_size, a.esp_gib)
    cfg["hostname"] = a.hostname
    cfg["timezone"] = a.timezone
    # An empty kb_layout: for any other value archinstall boots the half-installed system in
    # systemd-nspawn just to run `localectl set-keymap`, and that boot fails on the ISO ("Failed to
    # connect to system scope bus via machine transport"). The console keymap is written by the
    # custom command below instead (and kept by steps/05-base.sh); the session sets its own layout.
    cfg["locale_config"].update(sys_lang=a.lang, kb_layout="")
    # Custom commands run in the chroot after mkinitcpio, so the initramfs (sd-vconsole, the LUKS
    # prompt) has to be rebuilt when the keymap is not the kernel default.
    vconsole = f"printf 'KEYMAP=%s\\nFONT=default8x16\\n' {shlex.quote(a.keymap)} > /etc/vconsole.conf"
    if a.keymap != "us":
        vconsole += " && mkinitcpio -P"
    cfg["custom_commands"] = [vconsole]
    if a.repo_url:
        # archinstall aborts on a failing custom command, and it runs them before writing
        # /etc/fstab, so a network hiccup here must not fail the install: the clone is optional.
        user = shlex.quote(a.username)
        projects = shlex.quote(f"/home/{a.username}/projects")
        dest = shlex.quote(f"/home/{a.username}/projects/myLinuxSetup")
        cfg["custom_commands"].append(
            f"install -d -o {user} -g {user} {projects} && "
            f"sudo -u {user} git clone {shlex.quote(a.repo_url)} {dest} "
            f"|| echo 'myLinuxSetup: clone failed, clone it by hand after the first boot'"
        )
    check(cfg, a.disk_bytes)

    a.out_dir.mkdir(parents=True, exist_ok=True)
    (a.out_dir / "user_configuration.json").write_text(json.dumps(cfg, indent=2) + "\n")

    if not a.no_creds:
        luks, pw = os.environ.get("LUKS_PASSWORD"), os.environ.get("USER_PASSWORD")
        if not luks or not pw:
            sys.exit("error: LUKS_PASSWORD and USER_PASSWORD must be set")
        creds = {
            "encryption_password": luks,
            "users": [{"username": a.username, "!password": pw, "sudo": True, "groups": []}],
        }
        path = a.out_dir / "user_credentials.json"
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump(creds, f)


if __name__ == "__main__":
    main()
