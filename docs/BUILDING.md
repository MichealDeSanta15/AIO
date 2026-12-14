# Building AIO

Three things can be built from this repository:

| Target | Command | Needs Linux |
|---|---|---|
| The `aio` command, for testing | `./scripts/install-cli.sh` | no (bash only) |
| The installable ISO | `./scripts/build-iso.sh` | yes |
| Packages | `packaging/generate.sh` | yes |

---

## Quick start

```bash
git clone https://github.com/MichealDeSanta15/AIO.git
cd AIO

./scripts/dev-check.sh        # fast: syntax, lint, tests. No root.
./scripts/bootstrap-dev.sh    # checks/installs build prerequisites
./scripts/build-iso.sh        # produces out/aio-<date>.iso
./scripts/vm-test.sh          # boots it in QEMU
```

`dev-check.sh` is the one to run constantly. It takes seconds, needs no root,
and catches the mistakes that matter.

---

## On Windows

Do not try to build the ISO on Windows. `archiso` needs loop devices, mount
namespaces and btrfs. Use one of:

1. **WSL2 with Arch** — fastest for iterating on the CLI:

   ```powershell
   wsl --install -d ArchLinux
   ```

   Then inside WSL: `./scripts/bootstrap-dev.sh`.

2. **A Linux VM** (QEMU, VirtualBox, VMware, Hyper-V) with 40 GB disk and
   8 GB RAM. Clone the repo inside the guest and build there.

3. **A remote Linux box over SSH.**

Editing and committing from Windows is completely fine — Git handles the line
endings (`.gitattributes` is not needed because the tree is configured with
`core.autocrlf=input`). Only the ISO build needs Linux.

**Do not build on an NTFS mount.** Permissions and symlinks break. Build in the
native Linux filesystem (`~/AIO`), not `/mnt/c/...`.

---

## Build prerequisites (Arch)

```bash
sudo pacman -S --needed archiso squashfs-tools libisoburn btrfs-progs \
  dosfstools mtools base-devel git
```

`scripts/bootstrap-dev.sh` installs these for you after asking.

---

## What the build actually does

```
scripts/build-iso.sh
  ├── scripts/validate-profile.sh   structural checks, package names, syntax
  ├── scripts/stage-profile.sh      copies cli/ and configs/ into iso/airootfs/
  └── mkarchiso                     builds the squashfs and the ISO
```

Staging exists so the shipped image always matches the tested tree. Nothing is
duplicated by hand, and the staged output is git-ignored.

Build dependencies beyond `archiso` itself: `syslinux` (BIOS boot), `systemd`
(systemd-boot for UEFI), `squashfs-tools`, `libisoburn`, `btrfs-progs`,
`dosfstools`, `mtools`, `zstd`. `scripts/bootstrap-dev.sh` installs all of them
after asking.

---

## Building the macOS engine

Darling is not packaged for Arch, so it is built from source:

```bash
./scripts/prepare-darling.sh --check    # verify dependencies, build nothing
./scripts/prepare-darling.sh            # build and install
```

It installs into `~/.aio/darling`, so removing it is one `rm -rf`. The build is
long; run `--check` first so a missing dependency does not surface forty minutes
in.

---

## Testing the ISO

```bash
./scripts/vm-test.sh                       # 4 GB RAM, boots the newest ISO
./scripts/vm-test.sh --ram 4096 --uefi     # UEFI firmware
./scripts/vm-test.sh --fresh               # discard the previous disk
```

The VM disk persists in `out/disk.qcow2`, so you can install AIO into it once
and then keep updating without reinstalling.

To test the low-memory claim:

```bash
./scripts/vm-test.sh --ram 4096        # then inside the VM:
./scripts/bench-memory.sh --target-mb 1024
```

### From Windows, without WSL

`scripts/vm-test.ps1` does the same job with QEMU for Windows:

```powershell
winget install --id SoftwareFreedomConservancy.QEMU -e
# reopen the terminal so PATH is refreshed

.\scripts\vm-test.ps1                 # newest ISO, 4 GB RAM
.\scripts\vm-test.ps1 -RamMB 2048     # the low-memory test
.\scripts\vm-test.ps1 -Fresh          # throw the disk away
.\scripts\vm-test.ps1 -Install        # boot the installed system
```

It boots with BIOS (SeaBIOS), which needs no firmware files, and enables WHPX
acceleration when Virtual Machine Platform is available. Enable that feature in
Windows Features for a usable speed; without it QEMU falls back to software
emulation and everything is slow.

To get an ISO without Linux at all, download the artifact from the **Actions**
tab: open the newest `CI` run, scroll to `Artifacts`, and take `aio-iso`. It
contains the image and its checksum. Unzip it into `out\` so the script finds it.

---

## Testing the CLI without building anything

```bash
./scripts/install-cli.sh        # installs to /usr/local, needs sudo
aio version
aio doctor
```

Or run it straight from the tree, which is what the tests do:

```bash
./cli/aio help
AIO_STATE=/tmp/aio ./cli/aio apps
```

---

## Continuous integration

`.github/workflows/ci.yml` runs on every push to `main`:

| Job | What it checks |
|---|---|
| `lint` | `shellcheck`, executable bits, portability hazards |
| `cli-tests` | CLI test suite |
| `cli-tests-no-jq` | the fallback registry parser, via `AIO_NO_JQ=1` |
| `sandbox-tests` | 37 assertions on the real bubblewrap argument list |
| `registry-tests` | both parsers, with and without jq |
| `desktop-tests` | `.desktop` and MIME files parse and agree |
| `build-tests` | ELF, PE and Mach-O by magic bytes |
| `iso-build` | validates the profile, builds the ISO, uploads the artefact |
| `docs-check` | every referenced document exists |

The ISO job runs in a privileged `archlinux` container and takes roughly 15-25
minutes. Artefacts are kept for 7 days. If it fails, it opens an **issue**
containing the build log: job logs need authentication to read, and an issue
does not. That is how the build errors were found.

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `mkarchiso not found` | archiso missing | `sudo pacman -S archiso` |
| Build fails on a package name | typo in `iso/packages.x86_64` | `pacman -Si <name>` to verify |
| `Operation not permitted` during build | not root, or no loop devices (container without `--privileged`) | use `--privileged` or build on the host |
| ISO boots to a shell, no desktop | `sddm` not enabled or missing package | check `iso/packages.x86_64` |
| `aio: command not found` in the live session | staging did not run | run `./scripts/stage-profile.sh`, then rebuild |
| QEMU is unusably slow | no KVM | enable virtualisation in firmware; on Windows use WSL2 or a Linux host |

---

## Repository map

```
cli/        the aio command (bash)
configs/    shipped system configuration
docs/       design documentation
iso/        archiso profile -- this is what becomes the ISO
packaging/  PKGBUILDs and the package generator
plan/       the master plan
scripts/    build, test, benchmark, stage
tests/      CLI and integration test suites
```
