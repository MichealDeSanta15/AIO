#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- the sandbox: capability storage and bubblewrap construction.
#
# This file is the one place that decides what an application can reach. The
# claim in docs/03-security.md is only true if this file is correct, so the
# behaviour here is covered by tests/sandbox-test.sh, which inspects the real
# argument list handed to bubblewrap.
#
# Performance note: capabilities are loaded into a global associative array and
# read from it directly. They are never read through `$(caps_get ...)`, because
# a command substitution runs in a subshell and the cache would be discarded --
# which made a single launch spawn over a hundred short-lived processes.

# --- defaults --------------------------------------------------------------
# Mirrors configs/aio/sandbox.toml. Anything not listed is denied.
sandbox_cap_names() {
  printf '%s\n' network home camera microphone screen input usb gpu audio clipboard
}

sandbox_cap_default() {
  case "$1" in
    gpu|audio|clipboard) printf '1' ;;
    *)                   printf '0' ;;
  esac
}

# --- storage ---------------------------------------------------------------
# One key=value file per application. Deliberately not in the JSON registry:
# capabilities change far more often than an install does, and a flat file is
# trivially readable and repairable by hand.
caps_dir() { printf '%s/caps' "$(aio_state_dir)"; }

caps_file() { printf '%s/%s.conf' "$(caps_dir)" "$(slug "$1")"; }

declare -gA AIO_CAPS=()
declare -g  AIO_CAPS_ID=""

caps_invalidate() { AIO_CAPS=(); AIO_CAPS_ID=""; }

caps_init() {
  local id="$1" f
  f="$(caps_file "${id}")"
  [[ -f "${f}" ]] && return 0

  mkdir -p "$(caps_dir)"

  local cap block=""
  block="# AIO sandbox capabilities for ${id}"$'\n'
  block+="# 1 = allowed, 0 = denied. Edited by: aio sandbox ${id}"$'\n'
  for cap in $(sandbox_cap_names); do
    case "${cap}" in
      gpu|audio|clipboard) block+="${cap}=1"$'\n' ;;
      *)                   block+="${cap}=0"$'\n' ;;
    esac
  done
  printf '%s' "${block}" >"${f}"

  # Seed from the shipped defaults when a configuration file exists.
  local defaults="${AIO_SANDBOX_DEFAULTS:-/etc/aio/sandbox.toml}"
  [[ -f "${defaults}" ]] || defaults="${AIO_ROOT}/../configs/aio/sandbox.toml"
  if [[ -f "${defaults}" ]]; then
    local line key val
    while IFS= read -r line; do
      case "${line}" in
        '#'*|'['*|'') continue ;;
      esac
      key="${line%%=*}"
      val="${line#*=}"
      key="${key//[[:space:]]/}"
      val="${val//[[:space:]]/}"
      val="${val%%#*}"
      if [[ -n "${key}" && ( "${val}" == "0" || "${val}" == "1" ) ]]; then
        case "${key}" in
          network|home|camera|microphone|screen|input|usb|gpu|audio|clipboard)
            sed -i "s/^${key}=.*/${key}=${val}/" "${f}"
            ;;
        esac
      fi
    done <"${defaults}"
  fi
}

# Load an application's capabilities into AIO_CAPS. Cheap when already loaded.
caps_load() {
  local id="$1" f cap line k v
  if [[ "${AIO_CAPS_ID}" == "${id}" && "${#AIO_CAPS[@]}" -gt 0 ]]; then
    return 0
  fi

  caps_init "${id}"
  f="$(caps_file "${id}")"

  AIO_CAPS=()
  for cap in $(sandbox_cap_names); do
    case "${cap}" in
      gpu|audio|clipboard) AIO_CAPS[${cap}]=1 ;;
      *)                   AIO_CAPS[${cap}]=0 ;;
    esac
  done

  if [[ -f "${f}" ]]; then
    while IFS= read -r line; do
      case "${line}" in ''|'#'*) continue ;; esac
      k="${line%%=*}"
      v="${line#*=}"
      [[ -n "${AIO_CAPS[${k}]+set}" ]] && AIO_CAPS[${k}]="${v}"
    done <"${f}"
  fi

  AIO_CAPS_ID="${id}"
}

# Is <cap> allowed for <id>? Loads the cache if needed. No subshell.
caps_on() {
  local id="$1" cap="$2"
  caps_load "${id}"
  [[ "${AIO_CAPS[${cap}]:-0}" == "1" ]]
}

# caps_get <id> <cap> -> prints 0 or 1. For callers that need the value as text.
caps_get() {
  local id="$1" cap="$2"
  caps_load "${id}"
  if [[ -n "${AIO_CAPS[${cap}]+set}" ]]; then
    printf '%s' "${AIO_CAPS[${cap}]}"
  else
    sandbox_cap_default "${cap}"
  fi
}

# caps_set <id> <cap> <0|1>
caps_set() {
  local id="$1" cap="$2" value="$3" f
  f="$(caps_file "${id}")"

  case "${cap}" in
    network|home|camera|microphone|screen|input|usb|gpu|audio|clipboard) ;;
    *) return 1 ;;
  esac

  mkdir -p "$(caps_dir)"
  if [[ ! -f "${f}" ]]; then
    AIO_CAPS_ID=""
    caps_init "${id}"
  fi

  if [[ "${value}" == "1" || "${value}" == "0" ]]; then
    if grep -q "^${cap}=" "${f}"; then
      sed -i "s/^${cap}=.*/${cap}=${value}/" "${f}"
    else
      printf '%s=%s\n' "${cap}" "${value}" >>"${f}"
    fi
    caps_invalidate
  fi
  return 0
}

caps_set_all() {
  local id="$1" value="$2" cap
  for cap in $(sandbox_cap_names); do
    caps_set "${id}" "${cap}" "${value}"
  done
  caps_invalidate
}

caps_forget() {
  rm -f -- "$(caps_file "$1")"
  caps_invalidate
}

# --- bubblewrap argument construction --------------------------------------
#
# Prints one argument per line. The caller reads this into an array with a
# while-read loop, never with word splitting: paths can contain spaces.

# bwrap_args <id> <prefix> <mode>
bwrap_args() {
  local id="$1" prefix="$2" mode="${3:-default}"

  # A disabled sandbox prints nothing; the caller then runs the app directly.
  [[ "${mode}" == "off" ]] && return 0

  caps_load "${id}"

  local runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

  # Filesystem: the system is readable, nothing else is.
  printf '%s\n' --ro-bind /usr /usr
  printf '%s\n' --ro-bind /etc /etc
  [[ -d /opt ]] && printf '%s\n' --ro-bind /opt /opt
  printf '%s\n' --dev /dev
  printf '%s\n' --proc /proc
  printf '%s\n' --tmpfs /tmp
  printf '%s\n' --tmpfs /var/tmp

  # One private root per application. Nothing an application does is visible to
  # another application, whatever its ecosystem.
  if [[ -n "${prefix}" && -d "${prefix}" ]]; then
    printf '%s\n' --bind "${prefix}" "${prefix}"
  fi

  # The session runtime directory carries the Wayland socket and PipeWire.
  # It is bound because without it no graphical application can start, and it
  # contains sockets rather than user data.
  if [[ -d "${runtime}" ]]; then
    printf '%s\n' --bind "${runtime}" "${runtime}"
  fi

  # X11 socket, only when actually running under X11.
  if [[ -d /tmp/.X11-unix ]]; then
    printf '%s\n' --ro-bind /tmp/.X11-unix /tmp/.X11-unix
  fi

  # Namespaces. Network is separated unless the user granted it.
  printf '%s\n' --unshare-user
  printf '%s\n' --unshare-ipc
  printf '%s\n' --unshare-uts
  printf '%s\n' --unshare-cgroup
  [[ "${AIO_CAPS[network]:-0}" == "1" ]] || printf '%s\n' --unshare-net

  # The home directory is invisible unless granted.
  [[ "${AIO_CAPS[home]:-0}" == "1" ]] && printf '%s\n' --bind "${HOME}" "${HOME}"

  printf '%s\n' --die-with-parent
  printf '%s\n' --new-session

  # Environment.
  printf '%s\n' --setenv HOME "${HOME}"
  printf '%s\n' --setenv XDG_RUNTIME_DIR "${runtime}"
  printf '%s\n' --setenv PATH /usr/local/bin:/usr/bin:/bin
  [[ -n "${DISPLAY:-}" ]]         && printf '%s\n' --setenv DISPLAY "${DISPLAY}"
  [[ -n "${WAYLAND_DISPLAY:-}" ]] && printf '%s\n' --setenv WAYLAND_DISPLAY "${WAYLAND_DISPLAY}"
  [[ -n "${PULSE_SERVER:-}" ]]    && printf '%s\n' --setenv PULSE_SERVER "${PULSE_SERVER}"

  # Device access follows the capability model.
  [[ "${AIO_CAPS[gpu]:-0}" == "1" ]] && [[ -d /dev/dri ]] && \
    printf '%s\n' --dev-bind /dev/dri /dev/dri
  [[ "${AIO_CAPS[audio]:-0}" == "1" ]] && [[ -d /dev/snd ]] && \
    printf '%s\n' --dev-bind /dev/snd /dev/snd
  [[ "${AIO_CAPS[usb]:-0}" == "1" ]] && [[ -d /dev/bus/usb ]] && \
    printf '%s\n' --dev-bind /dev/bus/usb /dev/bus/usb

  # ntsync lets Wine use the kernel's Windows synchronisation primitives.
  [[ -e /dev/ntsync ]] && printf '%s\n' --dev-bind /dev/ntsync /dev/ntsync
  return 0
}

# sandbox_summary <id> -> human readable lines, used by perms and doctor.
sandbox_summary() {
  local id="$1" cap
  caps_load "${id}"
  for cap in $(sandbox_cap_names); do
    if [[ "${AIO_CAPS[${cap}]:-0}" == "1" ]]; then
      printf '%-12s allowed\n' "${cap}"
    else
      printf '%-12s denied\n' "${cap}"
    fi
  done
}

# sandbox_is_off <id>
sandbox_is_off() {
  [[ "$(registry_field "${id}" sandbox 2>/dev/null || printf default)" == "off" ]]
}