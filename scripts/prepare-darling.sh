#!/usr/bin/env bash
# Build Darling, the macOS compatibility layer, from source.
#
# Darling is not packaged for Arch, so this is how the macOS engine gets onto an
# AIO system. It is deliberately conservative: it checks every dependency,
# builds in a scratch directory, and installs into a prefix owned by the user.
#
# This is a long build (tens of minutes on a fast machine, longer otherwise).
# Run it once; scripts/prepare-engines.sh initialises the prefix afterwards.
#
# Usage:
#   ./scripts/prepare-darling.sh              build and install
#   ./scripts/prepare-darling.sh --check      check dependencies only
#   ./scripts/prepare-darling.sh --prefix DIR install somewhere else

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

PREFIX="${AIO_DARLING_ROOT:-${HOME}/.aio/darling}"
SRC="${AIO_DARLING_SRC:-${HOME}/.aio/src/darling}"
JOBS="$(nproc 2>/dev/null || printf '2')"
CHECK_ONLY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)  CHECK_ONLY=1; shift ;;
    --prefix) PREFIX="$2"; shift 2 ;;
    --jobs)   JOBS="$2"; shift 2 ;;
    --src)    SRC="$2"; shift 2 ;;
    -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
done

say()  { printf '==> %s\n' "$*"; }
ok()   { printf '  ok    %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

have() { command -v -- "$1" >/dev/null 2>&1; }

# --- dependencies ----------------------------------------------------------
# Darling's own documentation lists these; the exact set changes between
# releases, so a missing one is reported rather than guessed at.
REQUIRED=(git cmake make gcc g++ pkg-config bison flex)
DEVEL_PKGS=(
  fuse2 libcap libelf libbsd libmd libssl libxml2
  freetype2 fontconfig libjpeg-turbo libpng libtiff
  llvm clang python2 python
)

say "checking build dependencies"
missing=0
for tool in "${REQUIRED[@]}"; do
  if have "${tool}"; then ok "${tool}"; else printf '  MISSING  %s\n' "${tool}" >&2; missing=$((missing + 1)); fi
done

if have pacman; then
  say "checking development packages"
  for pkg in "${DEVEL_PKGS[@]}"; do
    if pacman -Qi "${pkg}" >/dev/null 2>&1; then
      ok "${pkg}"
    else
      printf '  MISSING  %s\n' "${pkg}" >&2
      missing=$((missing + 1))
    fi
  done
else
  warn "pacman not found; cannot verify development packages"
fi

if [[ "${missing}" -gt 0 ]]; then
  printf '\n' >&2
  warn "${missing} dependency problem(s). Install them, then run this again."
  warn "On Arch: sudo pacman -S base-devel fuse2 libcap libelf libbsd libmd \\"
  warn "           openssl libxml2 freetype2 fontconfig libjpeg-turbo libpng \\"
  warn "           libtiff llvm clang python2 python"
  exit 1
fi

[[ "${CHECK_ONLY}" -eq 1 ]] && { ok "all dependencies present"; exit 0; }

# --- source ----------------------------------------------------------------
say "fetching Darling"
mkdir -p "$(dirname -- "${SRC}")"
if [[ -d "${SRC}/.git" ]]; then
  ok "source already present at ${SRC}"
  if git -C "${SRC}" fetch --depth 1 origin master 2>/dev/null; then
    git -C "${SRC}" reset --hard origin/master >/dev/null
    ok "updated to the latest upstream commit"
  else
    warn "could not update; building what is checked out"
  fi
else
  git clone --depth 1 https://github.com/darlinghq/darling.git "${SRC}"
  ok "cloned into ${SRC}"
fi

# --- build -----------------------------------------------------------------
say "configuring"
BUILD="${SRC}/build"
mkdir -p "${BUILD}"

# Darling installs into a prefix it treats as a fake macOS root. Keep it out of
# the system prefix so removing it is a single directory delete.
cmake -S "${SRC}" -B "${BUILD}" \
  -DCMAKE_INSTALL_PREFIX="${PREFIX}" \
  -DCMAKE_BUILD_TYPE=Release

say "building with ${JOBS} jobs (this takes a while)"
cmake --build "${BUILD}" --parallel "${JOBS}"

say "installing into ${PREFIX}"
cmake --install "${BUILD}"

# --- verify ----------------------------------------------------------------
say "verifying"
BIN="${PREFIX}/bin/darling"
if [[ -x "${BIN}" ]]; then
  ok "darling installed at ${BIN}"
else
  die "build completed but ${BIN} is missing" "check the build output above"
fi

say "initialising the macOS prefix"
mkdir -p "${PREFIX}/Applications"
if DARLING_PREFIX="${PREFIX}" "${BIN}" shell -c 'true' >/dev/null 2>&1; then
  ok "prefix initialised"
else
  warn "prefix did not initialise; first launch may take longer"
fi

cat <<EOF

Done.

  engine   ${BIN}
  prefix   ${PREFIX}
  source   ${SRC}

Try it:
  aio install /path/to/SomeApp.dmg

To update later, run this script again; it reuses ${SRC}.
To remove it, delete ${PREFIX} and ${SRC}.
EOF