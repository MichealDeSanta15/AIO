#!/usr/bin/env bash
# Prepare the compatibility engines.
#
# Run at first boot and by the ISO build. Everything it does is idempotent:
# running it twice must not download twice or rebuild the baseline.
#
#   wine     create the shared baseline prefix, fetch DXVK and VKD3D
#   darling  verify the engine is present and its library cache exists
#
# It never runs anything as root unless it has to, and it never modifies the
# user's applications.

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

: "${AIO_WINE_ROOT:=${HOME}/.aio/wine}"
: "${AIO_DARLING_ROOT:=${HOME}/.aio/darling}"

DXVK_VERSION="${DXVK_VERSION:-2.5.3}"
VKD3D_VERSION="${VKD3D_VERSION:-2.14.1}"
CACHE="${AIO_WINE_ROOT}/.cache"
RUNTIME="${AIO_WINE_ROOT}/.runtime"
BASELINE="${AIO_WINE_ROOT}/.baseline"

say()  { printf '==> %s\n' "$*"; }
ok()   { printf '  ok    %s\n' "$*"; }
skip() { printf '  skip  %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }

have() { command -v -- "$1" >/dev/null 2>&1; }

# First line of a command's output, without the SIGPIPE trap.
first_line() {
  local out
  out="$("$@" 2>/dev/null || true)"
  printf '%s' "${out%%$'\n'*}"
}

# --- wine ------------------------------------------------------------------

prepare_wine() {
  say "Windows engine"

  if ! have wine || ! have wineboot; then
    warn "wine is not installed; skipping"
    warn "install it with: sudo pacman -S wine wine-mono wine-gecko"
    return 0
  fi

  ok "wine $(first_line wine --version)"

  mkdir -p "${CACHE}" "${RUNTIME}"

  # The baseline prefix is created once and reflinked for every application.
  # A shared read-only baseline is what makes per-app isolation affordable.
  if [[ -d "${BASELINE}" ]]; then
    skip "baseline prefix already exists"
  else
    say "creating the baseline Windows environment (this takes a minute)"
    if WINEPREFIX="${BASELINE}" WINEARCH=win64 WINEDEBUG=-all \
         wineboot --init >/dev/null 2>&1; then
      ok "baseline prefix created at ${BASELINE}"
      printf '%s\n' "$(first_line wine --version)" \
        >"${BASELINE}/.aio-version"
    else
      warn "wineboot failed; per-app prefixes will be created from scratch"
    fi
  fi

  # Direct3D translation. Without this, D3D9/10/11 calls fall back to Wine's
  # own OpenGL path, which is far slower and less compatible.
  if [[ -d "${RUNTIME}/dxvk" ]]; then
    skip "DXVK already staged"
  else
    say "fetching DXVK ${DXVK_VERSION}"
    fetch_and_stage_dxvk || warn "DXVK not staged; 3D applications will be slower"
  fi

  if [[ -d "${RUNTIME}/vkd3d" ]]; then
    skip "VKD3D already staged"
  else
    say "fetching VKD3D-Proton ${VKD3D_VERSION}"
    fetch_and_stage_vkd3d || warn "VKD3D not staged; Direct3D 12 will be limited"
  fi

  # ntsync is a kernel interface Wine uses for Windows synchronisation objects.
  # Presence is detected, not required: older kernels fall back to esync/fsync.
  if [[ -e /dev/ntsync ]]; then
    ok "ntsync is available"
  else
    skip "ntsync not available (kernel 6.14+ provides it); using fsync"
  fi
}

fetch_and_stage_dxvk() {
  local url="https://github.com/doitsujin/dxvk/releases/download/v${DXVK_VERSION}/dxvk-${DXVK_VERSION}.tar.gz"
  local tarball="${CACHE}/dxvk-${DXVK_VERSION}.tar.gz"
  local dir="${RUNTIME}/dxvk"

  have curl || { warn "curl is not installed"; return 1; }

  [[ -f "${tarball}" ]] || curl -fL --retry 3 -o "${tarball}" "${url}" || return 1

  # Verify the download is a real gzip archive before trusting it.
  gzip -t "${tarball}" 2>/dev/null || { warn "DXVK archive is corrupt"; rm -f -- "${tarball}"; return 1; }

  local tmp
  tmp="$(mktemp -d)"
  tar -xzf "${tarball}" -C "${tmp}" || { rm -rf -- "${tmp}"; return 1; }

  local src
  src="$(find "${tmp}" -maxdepth 2 -type d -name x64 2>/dev/null | head -n 1 || true)"
  [[ -n "${src}" ]] || { warn "unexpected DXVK layout"; rm -rf -- "${tmp}"; return 1; }
  src="$(dirname -- "${src}")"

  mkdir -p "${dir}"
  cp -a -- "${src}/x64" "${dir}/x64"
  cp -a -- "${src}/x32" "${dir}/x32" 2>/dev/null || true
  rm -rf -- "${tmp}"

  ok "DXVK ${DXVK_VERSION} staged in ${dir}"
}

fetch_and_stage_vkd3d() {
  local url="https://github.com/HansKristian-Work/vkd3d-proton/releases/download/v${VKD3D_VERSION}/vkd3d-proton-${VKD3D_VERSION}.tar.zst"
  local tarball="${CACHE}/vkd3d-${VKD3D_VERSION}.tar.zst"
  local dir="${RUNTIME}/vkd3d"

  have curl || { warn "curl is not installed"; return 1; }
  have zstd || { warn "zstd is not installed"; return 1; }
  have tar  || { warn "tar is not installed"; return 1; }

  [[ -f "${tarball}" ]] || curl -fL --retry 3 -o "${tarball}" "${url}" || return 1

  local tmp
  tmp="$(mktemp -d)"
  tar --zstd -xf "${tarball}" -C "${tmp}" || { rm -rf -- "${tmp}"; return 1; }

  local src
  src="$(find "${tmp}" -maxdepth 2 -type d -name x64 2>/dev/null | head -n 1 || true)"
  [[ -n "${src}" ]] || { warn "unexpected VKD3D layout"; rm -rf -- "${tmp}"; return 1; }
  src="$(dirname -- "${src}")"

  mkdir -p "${dir}"
  cp -a -- "${src}/x64" "${dir}/x64"
  cp -a -- "${src}/x86" "${dir}/x86" 2>/dev/null || true
  rm -rf -- "${tmp}"

  ok "VKD3D ${VKD3D_VERSION} staged in ${dir}"
}

# --- darling ---------------------------------------------------------------

prepare_darling() {
  say "macOS engine"

  local bin=""
  if have darling; then
    bin="$(command -v darling)"
  elif [[ -x "${AIO_DARLING_ROOT}/bin/darling" ]]; then
    bin="${AIO_DARLING_ROOT}/bin/darling"
  fi

  if [[ -z "${bin}" ]]; then
    warn "darling is not installed; skipping"
    warn "it must be built from source: see docs/BUILDING.md"
    return 0
  fi

  ok "darling found at ${bin}"

  local prefix="${AIO_DARLING_ROOT}/prefix"
  mkdir -p "${prefix}/Applications"

  # Darling keeps a shared library cache. Building it once here avoids doing it
  # on the first launch of every application.
  if [[ -f "${prefix}/.aio-initialised" ]]; then
    skip "macOS prefix already initialised"
  else
    say "initialising the macOS prefix"
    if DARLING_PREFIX="${prefix}" \
       "${bin}" shell -c 'true' >/dev/null 2>&1; then
      ok "macOS prefix initialised"
    else
      warn "could not initialise the prefix; it may need a first run"
    fi
    : >"${prefix}/.aio-initialised"
  fi

  if have dmg2img; then
    ok "dmg2img is available for reading disk images"
  else
    skip "dmg2img is not installed; .dmg support relies on Darling alone"
  fi
}

# --- main ------------------------------------------------------------------

TARGETS=("$@")
[[ "${#TARGETS[@]}" -eq 0 ]] && TARGETS=(wine darling)

for target in "${TARGETS[@]}"; do
  case "${target}" in
    wine)    prepare_wine ;;
    darling) prepare_darling ;;
    *)       warn "unknown engine '${target}'" ;;
  esac
  printf '\n'
done

say "done"
