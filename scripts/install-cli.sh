#!/usr/bin/env bash
# Install the aio CLI on the current machine, for testing without building an ISO.
#
# Usage: sudo ./scripts/install-cli.sh          install to /usr/local
#        ./scripts/install-cli.sh --prefix ~/x  install somewhere else
#        ./scripts/install-cli.sh --uninstall

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"
PREFIX="/usr/local"

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

UNINSTALL=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --prefix)    PREFIX="${2%/}"; shift 2 ;;
    --uninstall) UNINSTALL=1; shift ;;
    *) die "unknown option: $1" ;;
  esac
done

BIN_DIR="${PREFIX}/bin"
LIB_DST="${PREFIX}/lib/aio"

if [[ "${UNINSTALL}" -eq 1 ]]; then
  say "removing ${BIN_DIR}/aio and ${LIB_DST}"
  rm -f -- "${BIN_DIR}/aio"
  rm -rf -- "${LIB_DST}"
  say "done (your app registry was left untouched)"
  exit 0
fi

say "installing aio to ${PREFIX}"
mkdir -p "${BIN_DIR}" "${LIB_DST}"

install -m 0755 "${ROOT}/cli/aio" "${BIN_DIR}/aio"
install -m 0644 "${ROOT}"/cli/lib/*.sh "${LIB_DST}/"

say "installed: ${BIN_DIR}/aio"
say "libraries: ${LIB_DST}"

if ! case ":${PATH}:" in *":${BIN_DIR}:"*) true ;; *) false ;; esac; then
  warn "${BIN_DIR} is not in your PATH"
  warn "add this to your shell profile: export PATH=\"${BIN_DIR}:\$PATH\""
fi

say "trying it out"
AIO_STATE="${PREFIX}/var/lib/aio" "${BIN_DIR}/aio" version

cat <<EOF

Next:
  aio doctor
  aio install /path/to/some-setup.exe

EOF
