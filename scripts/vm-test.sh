#!/usr/bin/env bash
# Boot the most recent AIO ISO in QEMU.
#
# Usage: ./scripts/vm-test.sh [iso] [--ram MB] [--uefi] [--fresh]

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"
OUT="${ROOT}/out"

RAM_MB=4096
UEFI=0
FRESH=0
ISO=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ram)   RAM_MB="$2"; shift 2 ;;
    --uefi)  UEFI=1; shift ;;
    --fresh) FRESH=1; shift ;;
    -h|--help)
      sed -n '2,8p' "$0"; exit 0 ;;
    *)       ISO="$1"; shift ;;
  esac
done

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v qemu-system-x86_64 >/dev/null 2>&1 \
  || die "qemu not installed" "sudo pacman -S qemu-full"

if [[ -z "${ISO}" ]]; then
  ISO="$(find "${OUT}" -maxdepth 1 -name 'aio-*.iso' -printf '%T@ %p\n' 2>/dev/null \
         | sort -n | tail -n 1 | cut -d' ' -f2-)"
fi

[[ -n "${ISO}" && -f "${ISO}" ]] || die "no ISO found" "run ./scripts/build-iso.sh first"

DISK="${OUT}/disk.qcow2"
if [[ "${FRESH}" -eq 1 ]]; then
  say "discarding existing disk"
  rm -f -- "${DISK}"
fi
[[ -f "${DISK}" ]] || qemu-img create -f qcow2 "${DISK}" 30G >/dev/null

say "booting $(basename "${ISO}") with ${RAM_MB} MB RAM"

# QEMU device options are comma-separated within single arguments; ShellCheck
# mistakes them for array separators.
# shellcheck disable=SC2054
ARGS=(
  -m "${RAM_MB}"
  -smp 4
  -enable-kvm
  -cpu host
  -machine q35
  -device virtio-vga-gl
  -display 'gtk,gl=on'
  -device virtio-net-pci,netdev=n0
  -netdev user,id=n0
  -device virtio-blk-pci,drive=d0
  -drive "file=${DISK},if=none,id=d0,format=qcow2"
  -device qemu-xhci
  -device usb-tablet
  -cdrom "${ISO}"
  -boot d
)
if [[ ! -w /dev/kvm ]]; then
  warn "KVM not available -- falling back to software emulation (slow)"
  ARGS=("${ARGS[@]/#-enable-kvm/}")
  ARGS=("${ARGS[@]/#-cpu host/-cpu max}")
fi

if [[ "${UEFI}" -eq 1 ]]; then
  OVMF="$(find /usr/share/edk2-ovmf /usr/share/ovmf -name 'OVMF_CODE*.fd' 2>/dev/null | head -n1 || true)"
  if [[ -n "${OVMF}" ]]; then
    ARGS+=(-drive "if=pflash,format=raw,readonly=on,file=${OVMF}")
  else
    warn "UEFI firmware not found -- install edk2-ovmf"
  fi
fi

say "when you are done, quit the VM window and the disk stays in out/disk.qcow2"
exec qemu-system-x86_64 "${ARGS[@]}"
