#!/usr/bin/env bash
# Bootstrap a development machine for AIO.
#
# Works on Arch (native), and on Windows/macOS by telling you what to use instead.
# This script never modifies your system without telling you first.

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

detect() {
  case "$(uname -s)" in
    Linux*)  printf 'linux' ;;
    Darwin*) printf 'macos' ;;
    MINGW*|MSYS*|CYGWIN*) printf 'windows' ;;
    *)       printf 'unknown' ;;
  esac
}

OS="$(detect)"
say "host: ${OS} ($(uname -m))"

# --- host-specific guidance -------------------------------------------------

case "${OS}" in
  windows)
    cat <<'EOF'

You are on Windows. That is fine -- do not try to build the ISO here.

Recommended setup:
  1. Install WSL2 with Arch, or use a full VM.
       wsl --install -d ArchLinux      (or use your preferred Arch WSL image)
  2. Inside WSL, run:  ./scripts/bootstrap-dev.sh
  3. Build the ISO inside WSL or a VM. Do not build on NTFS.

Alternatively run the whole flow inside a Linux VM (QEMU/VirtualBox/VMware):
  - give it 40 GB disk, 8 GB RAM, 4 cores
  - install Arch, clone this repo, run this script

Why: archiso needs loop devices, btrfs and root; those are not available
natively on Windows, and building on a NTFS mount breaks permissions.

You can still edit files and use git on Windows normally. Git handles this fine.
EOF
    exit 0
    ;;
  macos)
    cat <<'EOF'

You are on macOS. The ISO must be built on Linux (archiso needs loop devices,
mount namespaces and btrfs). Use a Linux VM:

  - UTM or VMware Fusion with an Arch guest, or
  - a remote Linux box over SSH.

You can edit and commit from macOS freely; only the ISO build needs Linux.
EOF
    exit 0
    ;;
  linux)
    : ;;
  *)
    die "unsupported host: ${OS}"
    ;;
esac

# --- Linux checks -----------------------------------------------------------

is_arch() { [[ -f /etc/arch-release ]] || grep -qi '^ID=arch' /etc/os-release 2>/dev/null; }

if ! is_arch; then
  warn "this does not look like Arch Linux."
  warn "AIO builds with archiso; install Arch or run an Arch container."
  warn "Continuing anyway so you can inspect the checks."
fi

say "checking prerequisites"
missing=()
for bin in git make curl; do
  command -v "${bin}" >/dev/null 2>&1 || missing+=("${bin}")
done

if [[ ${#missing[@]} -gt 0 ]]; then
  say "installing missing base tools: ${missing[*]}"
  if is_arch; then
    sudo pacman -S --needed --noconfirm "${missing[@]}"
  else
    die "install these manually: ${missing[*]}"
  fi
fi

# Build-only dependencies (needed for the ISO, not for editing).
BUILD_DEPS=(
  archiso squashfs-tools libisoburn btrfs-progs dosfstools mtools
  syslinux systemd grub efibootmgr zstd
)

say "the following packages are required to build the ISO:"
printf '    %s\n' "${BUILD_DEPS[@]}"
printf '\n'
read -r -p "install them now? [y/N] " reply
if [[ "${reply}" =~ ^[Yy]$ ]]; then
  sudo pacman -S --needed --noconfirm "${BUILD_DEPS[@]}"
else
  warn "skipped -- the ISO will not build until these are installed"
fi

# --- repository checks ------------------------------------------------------

say "checking the working tree"
git -C "${ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || die "not a git repository: ${ROOT}"

if ! git -C "${ROOT}" remote get-url origin >/dev/null 2>&1; then
  warn "no 'origin' remote configured"
fi

say "checking the CLI"
if [[ -x "${ROOT}/cli/aio" ]]; then
  AIO_STATE="${ROOT}/out/state" "${ROOT}/cli/aio" version \
    || die "the CLI does not run"
else
  chmod +x "${ROOT}/cli/aio" "${ROOT}"/cli/lib/*.sh 2>/dev/null || true
fi

say "running the fast test suite"
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck -x "${ROOT}/cli/aio" "${ROOT}"/cli/lib/*.sh "${ROOT}"/scripts/*.sh; then
    say "shellcheck clean"
  else
    warn "shellcheck reported issues (not fatal in bootstrap)"
  fi
else
  warn "shellcheck not installed -- skipping lint"
fi

cat <<EOF

Ready.

Next steps:
  ./scripts/build-iso.sh      build the installable image
  ./scripts/vm-test.sh        boot it in QEMU
  ./scripts/install-cli.sh    install 'aio' on this machine for quick testing

EOF
