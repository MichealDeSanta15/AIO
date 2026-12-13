#!/usr/bin/env bash
# Build the AIO ISO from the archiso profile in iso/.
#
# Requirements (Arch): archiso squashfs-tools libisoburn btrfs-progs dosfstools mtools
# Must run on Linux, as root for the mount steps (mkarchiso uses sudo internally).

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"
OUT="${ROOT}/out"
PROFILE="${ROOT}/iso"

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == "Linux" ]] || die "the ISO must be built on Linux"

command -v mkarchiso >/dev/null 2>&1 \
  || die "mkarchiso not found -- install 'archiso' (sudo pacman -S archiso)"

[[ -d "${PROFILE}" ]] || die "profile directory missing: ${PROFILE}"
[[ -f "${PROFILE}/profiledef.sh" ]] || die "not an archiso profile: ${PROFILE}"

say "validating the profile"
"${ROOT}/scripts/validate-profile.sh"

say "staging the tree into the profile"
"${ROOT}/scripts/stage-profile.sh"

mkdir -p "${OUT}/work"

say "building AIO ISO"
say "  profile : ${PROFILE}"
say "  work    : ${OUT}/work"
say "  output  : ${OUT}"

# mkarchiso wants root. Run it through sudo but keep the output owned by us.
sudo mkarchiso -v -w "${OUT}/work" -o "${OUT}" "${PROFILE}"

ISO="$(find "${OUT}" -maxdepth 1 -name 'aio-*.iso' -printf '%T@ %p\n' 2>/dev/null \
       | sort -n | tail -n 1 | cut -d' ' -f2-)"

[[ -n "${ISO}" ]] || die "build finished but no ISO was produced"

say "hashing"
( cd -- "$(dirname -- "${ISO}")" && sha256sum "$(basename -- "${ISO}")" >"$(basename -- "${ISO}").sha256" )

SIZE="$(du -h "${ISO}" | cut -f1)"
say "done"
printf '\n  %s  (%s)\n\n' "${ISO}" "${SIZE}"
say "boot it with: ./scripts/vm-test.sh"
