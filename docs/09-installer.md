# 09 - Installing AIO

The live image boots to a desktop. This document specifies how a user gets from
there to an installed system.

The original plan called for Calamares. Calamares is not in the Arch
repositories, only the AUR, and shipping an AUR-built graphical installer
before the package repository exists adds a large, fragile dependency to the
first release. **M1 ships a terminal installer instead**, with Calamares
revisited in M2 once the repository is published.

This is a scope cut, taken deliberately and recorded here rather than quietly.

---

## Command

```bash
aio install-system
```

Runs as a normal user, elevates with `opendoas` for the disk operations, and
prompts for everything it needs.

### Modes

| Mode | Behaviour |
|---|---|
| `--dry-run` | Print the full plan and every command. Change nothing. |
| `--guided` | Ask questions, show the plan, require confirmation. Default. |
| `--config FILE` | Unattended: read answers from a TOML file. For testing. |

`--dry-run` is not an afterthought. It is how the installer is tested in CI:
the plan for a matrix of disk layouts is generated and checked, with no disk
ever touched.

---

## What it does

1. **Detect the live medium.** Refuse to install onto the device AIO booted
   from. Check the target is not mounted anywhere.
2. **Probe the target.** Size, existing partitions, whether it is removable,
   whether it currently holds another OS.
3. **Plan the layout.** Print it. Require confirmation.
4. **Partition** with `sgdisk`, then `mkfs`/`mkswap`.
5. **Create subvolumes** and mount them.
6. **`pacstrap`** the base system plus the AIO packages from the live medium.
7. **Generate `fstab`** with UUIDs, not device names.
8. **Chroot configuration**: locale, timezone, hostname, users, `mkinitcpio`,
   `systemd-boot` or GRUB, `aio` installation, desktop integration, services.
9. **Snapshot** the finished system as `@install-clean` so the first boot can
   be rolled back to a known-good state.
10. **Unmount, report, offer to reboot.**

---

## Disk layout

### Single disk, erase everything (the common case)

```
ESP          512 MiB   FAT32        /boot
swap         = RAM, max 8 GiB        (optional; zram is the primary swap)
root         rest      btrfs        subvolumes below
```

btrfs subvolumes on the root partition:

| Subvolume | Mount | Purpose |
|---|---|---|
| `@` | `/` | the small writable root |
| `@home` | `/home` | user data, snapshotted separately |
| `@var` | `/var` | mutable state, not snapshotted with `/` |
| `@snapshots` | `/.snapshots` | snapshots, excluded from their own snapshots |
| `@log` | `/var/log` | logs survive a rollback of `/` |

This is the layout assumed by `aio snapshot` and `aio rollback`.

### Dual boot alongside Windows

Detect an existing ESP, reuse it, install AIO's bootloader files into
`/boot/EFI/AIO` without touching `EFI/Microsoft`. Do **not** shrink anything
automatically: if there is no unallocated space, say so and stop. Silent
partition resizing is how installers destroy people's data.

### Whole-disk encryption

LUKS2 on the root partition, with `cryptsetup`. Requires a password of at least
12 characters and prints the recovery instructions before proceeding.

---

## Bootloader

Prefer **systemd-boot** on UEFI: one file per entry, readable, and rollback is
editing a line. Fall back to **GRUB** on BIOS or when the user asks for it.

The kernel is installed as a **unified kernel image** (UKI) where the firmware
supports it, which is what makes Secure Boot signing a single artefact later.

---

## Safety rules

These are not negotiable, and each has a test.

1. **Never write to the device AIO booted from.** Resolve it by UUID and refuse.
2. **Never proceed while the target has mounted partitions.**
3. **Never resize or delete a partition without an explicit, typed confirmation
   naming the device.**
4. **Never guess the target.** A single-disk system still asks.
5. **Write `fstab` by UUID.** Device names reorder between boots.
6. **`--dry-run` must be genuinely read-only.** It is the CI path.
7. **Fail closed.** On any unexpected state, stop; do not "try something".

---

## Testing

`tests/installer-test.sh` runs in CI against loopback files, never real disks:

| Case | Expected |
|---|---|
| dry-run, single disk | a plan is produced, nothing is written |
| dry-run, disk with existing ESP | the ESP is reused, not formatted |
| dry-run, no free space | a clear refusal, exit non-zero |
| target equals the live medium | refusal naming the reason |
| target has a mounted partition | refusal |
| config with a missing field | validation error naming the field |

The partitioning code is exercised against `losetup` files in the CI container,
which is the closest thing to a real disk that can run unattended.

---

## What M1 does not include

| Missing | Why | When |
|---|---|---|
| Graphical installer | out of scope until the package repo exists | M2 |
| Encrypted `/boot` | needs a separate boot design | later |
| RAID | rare for the target user | later |
| Network install | the live medium has everything | not planned |
| Shrinking an existing partition | dangerous, and not this project's job | never |

---

## Why a terminal installer is not a downgrade

The audience for v0.1 is people who will run `aio doctor` and `aio build`.
A text installer with a `--dry-run` that shows exactly what will happen is
**more** trustworthy than a graphical one that hides it, and it can be tested
in CI. The graphical installer can come later, when there is a repository to
install from and a release worth polishing.