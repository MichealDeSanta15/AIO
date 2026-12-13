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

# mkarchiso must run as root. In a container we already are, and `sudo` may not
# even be installed, so only escalate when necessary.
if [[ "${EUID}" -eq 0 ]]; then
  MKARCHISO=(mkarchiso)
  chown -R 0:0 "${OUT}" 2>/dev/null || true
else
  command -v sudo >/dev/null 2>&1 \
    || die "must run as root, or install sudo" "sudo mkarchiso needs root for mounts"
  MKARCHISO=(sudo mkarchiso)
fi

say "building AIO ISO"
say "  profile : ${PROFILE}"
say "  work    : ${OUT}/work"
say "  output  : ${OUT}"

# Let the artefact check below produce the error message, so a failure always
# points at the log rather than at an opaque exit code.
"${MKARCHISO[@]}" -v -w "${OUT}/work" -o "${OUT}" "${PROFILE}" 2>&1 \
  | tee "${OUT}/build.log" || true

# The pipeline above hides mkarchiso's exit status under pipefail, so check the
# artefact instead of the exit code.
ISO="$(find "${OUT}" -maxdepth 1 -name 'aio-*.iso' -printf '%T@ %p\n' 2>/dev/null \
       | sort -n | tail -n 1 | cut -d' ' -f2-)"

[[ -n "${ISO}" ]] || die "build finished but no ISO was produced" \
  "see ${OUT}/build.log for the reason"

say "hashing"
( cd -- "$(dirname -- "${ISO}")" && sha256sum "$(basename -- "${ISO}")" >"$(basename -- "${ISO}").sha256" )

SIZE="$(du -h "${ISO}" | cut -f1)"
say "done"
printf '\n  %s  (%s)\n\n' "${ISO}" "${SIZE}"
say "boot it with: ./scripts/vm-test.sh"
