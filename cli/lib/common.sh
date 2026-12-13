#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- shared helpers.
# Sourced by every subcommand. No side effects on source.

# --- colour ---------------------------------------------------------------
# These are shell globals consumed by other sourced files, so ShellCheck
# cannot see every use from here.
# shellcheck disable=SC2034
if [[ -t 1 ]] && [[ "${NO_COLOR:-}" == "" ]]; then
  C_RESET=$'\033[0m' C_BOLD=$'\033[1m' C_DIM=$'\033[2m'
  C_RED=$'\033[31m' C_GREEN=$'\033[32m' C_YELLOW=$'\033[33m'
  C_BLUE=$'\033[34m' C_CYAN=$'\033[36m'
else
  C_RESET='' C_BOLD='' C_DIM='' C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_CYAN=''
fi

# --- output ---------------------------------------------------------------
info()  { printf '%s\n' "$*"; }
ok()    { printf '%s%s%s\n' "${C_GREEN}" "$*" "${C_RESET}"; }
warn()  { printf '%s%s%s\n' "${C_YELLOW}" "$*" "${C_RESET}" >&2; }
err()   { printf '%s%s%s\n' "${C_RED}" "$*" "${C_RESET}" >&2; }
hint()  { printf '%s%s%s\n' "${C_DIM}" "$*" "${C_RESET}" >&2; }
step()  { printf '%s==>%s %s\n' "${C_BLUE}${C_BOLD}" "${C_RESET}" "$*"; }

die() {
  local msg="${1:-failed}" why="${2:-}"
  err "aio: ${msg}"
  [[ -n "${why}" ]] && hint "     ${why}"
  exit 1
}

# --- environment ----------------------------------------------------------
: "${AIO_STATE:=/var/lib/aio}"
: "${AIO_USER_STATE:=${XDG_STATE_HOME:-${HOME}/.local/state}/aio}"
: "${AIO_APPS_FILE:=${AIO_STATE}/apps.jsonl}"
: "${AIO_AUDIT_FILE:=${AIO_STATE}/audit.log}"
: "${AIO_WINE_ROOT:=${HOME}/.aio/wine}"
: "${AIO_DARLING_ROOT:=${HOME}/.aio/darling}"

# --- paths ----------------------------------------------------------------
aio_state_dir() {
  if [[ -w "${AIO_STATE}" ]] || mkdir -p "${AIO_STATE}" 2>/dev/null; then
    printf '%s' "${AIO_STATE}"
  else
    # Unprivileged fallback: keep a per-user registry.
    local d="${AIO_USER_STATE}"
    mkdir -p "${d}"
    printf '%s' "${d}"
  fi
}

# --- utilities ------------------------------------------------------------
have() {
  # AIO_NO_JQ forces the fallback parser, for testing and for anyone who wants
  # the minimal path. Everything that needs jq checks through here.
  if [[ "${1}" == "jq" && "${AIO_NO_JQ:-0}" == "1" ]]; then
    return 1
  fi
  command -v -- "$1" >/dev/null 2>&1
}

# A python3 that actually runs. Windows ships a Microsoft Store alias that
# exists on PATH and always fails, so `command -v` is not enough.
usable_python3() {
  if [[ -n "${AIO_PY3_USABLE+x}" ]]; then
    [[ "${AIO_PY3_USABLE}" == "1" ]]
    return
  fi
  local ver=""
  if have python3; then
    ver="$(python3 -c 'import sys; print(sys.version_info[0])' 2>/dev/null || true)"
  fi
  if [[ "${ver}" == "3" ]]; then
    AIO_PY3_USABLE=1
  else
    AIO_PY3_USABLE=0
  fi
  [[ "${AIO_PY3_USABLE}" == "1" ]]
}

# require <cmd> <package-hint>
require() {
  have "$1" || die "missing dependency '$1'" "install it with: aio install $2"
}

# First line of a command's output, without the SIGPIPE trap.
first_line() {
  local out
  out="$("$@" 2>/dev/null || true)"
  printf '%s' "${out%%$'\n'*}"
}
human_bytes() {
  local b="${1:-0}"
  awk -v b="${b}" 'BEGIN{
    split("B KiB MiB GiB TiB",u," "); i=1
    while (b>=1024 && i<5) { b/=1024; i++ }
    printf (i==1 ? "%d%s" : "%.1f%s"), b, u[i]
  }'
}

lower() { printf '%s' "${1,,}"; }

# Extension of a path, lowercased, without the dot.
ext_of() {
  local base="${1##*/}"
  [[ "${base}" == *.* ]] || { printf ''; return; }
  lower "${base##*.}"
}

# Is this a directory that looks like a macOS app bundle?
is_app_bundle() {
  [[ -d "$1" && "$1" == *.app ]]
}

# Strip spaces and punctuation into a registry-safe id.
slug() {
  printf '%s' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/[^a-z0-9]\+/-/g' -e 's/^-//' -e 's/-$//'
}

# --- audit ----------------------------------------------------------------
audit() {
  local ev="$1" app="${2:--}" detail="${3:-}"
  local file
  file="$(aio_state_dir)/audit.log"
  printf '{"t":"%s","ev":"%s","app":"%s","detail":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${ev}" "${app}" "${detail}" \
    >>"${file}" 2>/dev/null || true
}

# --- confirmation ---------------------------------------------------------
# confirm <question>  -> 0 if yes
confirm() {
  [[ "${AIO_ASSUME_YES:-0}" == "1" ]] && return 0
  [[ -t 0 ]] || return 0
  local reply
  read -r -p "$1 [y/N] " reply
  [[ "${reply}" =~ ^[Yy]$ ]]
}
