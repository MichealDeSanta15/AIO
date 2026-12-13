#!/usr/bin/env bash
# Stage this repository's files into the archiso profile, then build.
#
# Keeping staging in a script means the shipped ISO always matches the tree
# that was tested, and nothing has to be committed twice.

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"
PROFILE="${ROOT}/iso"
STAGE="${PROFILE}/airootfs"

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

[[ -d "${PROFILE}" ]] || die "profile directory missing: ${PROFILE}"

say "installing the AIO command"
install -d -m 0755 "${STAGE}/usr/local/bin" "${STAGE}/usr/local/lib/aio"
install -m 0755 "${ROOT}/cli/aio" "${STAGE}/usr/local/bin/aio"
install -m 0644 "${ROOT}"/cli/lib/*.sh "${STAGE}/usr/local/lib/aio/"

say "installing the engine preparation script"
install -d -m 0755 "${STAGE}/usr/local/lib/aio/scripts"
install -m 0755 "${ROOT}/scripts/prepare-engines.sh" \
  "${STAGE}/usr/local/lib/aio/scripts/prepare-engines.sh"

say "staging system configuration"
install -d -m 0755 \
  "${STAGE}/etc/systemd" \
  "${STAGE}/etc/sysctl.d" \
  "${STAGE}/etc/aio" \
  "${STAGE}/usr/share/aio" \
  "${STAGE}/usr/share/mime/packages" \
  "${STAGE}/usr/share/applications"

install -m 0644 "${ROOT}/configs/zram-generator.conf" \
  "${STAGE}/etc/systemd/zram-generator.conf"
install -m 0644 "${ROOT}/configs/oomd.conf" \
  "${STAGE}/etc/systemd/oomd.conf"
install -m 0644 "${ROOT}/configs/sysctl.d/90-aio.conf" \
  "${STAGE}/etc/sysctl.d/90-aio.conf"
install -m 0644 "${ROOT}/configs/nftables.conf" \
  "${STAGE}/etc/nftables.conf"
install -m 0644 "${ROOT}/configs/aio/sandbox.toml" \
  "${STAGE}/etc/aio/sandbox.toml"
install -m 0644 "${ROOT}/configs/aio/compat.db.json" \
  "${STAGE}/usr/share/aio/compat.db.json"

say "staging desktop integration"
install -m 0644 "${ROOT}/configs/mime/aio.xml" \
  "${STAGE}/usr/share/mime/packages/aio.xml"
install -m 0644 "${ROOT}/configs/applications/aio-install.desktop" \
  "${STAGE}/usr/share/applications/aio-install.desktop"

say "staging documentation for offline reference"
install -d -m 0755 "${STAGE}/usr/share/doc/aio"
install -m 0644 "${ROOT}"/*.md "${STAGE}/usr/share/doc/aio/" 2>/dev/null || true
install -m 0644 "${ROOT}"/docs/*.md "${STAGE}/usr/share/doc/aio/" 2>/dev/null || true

say "staging the AIO version marker"
printf '%s\n' "$(git -C "${ROOT}" rev-parse --short HEAD 2>/dev/null || printf 'unknown')" \
  >"${STAGE}/etc/aio/build-id"

say "staging complete"
printf '\n'
find "${STAGE}/usr/local" -type f | sed "s|${ROOT}/||" | sed 's/^/  /'
