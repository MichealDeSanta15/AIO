#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- the sandbox: capability storage and bubblewrap construction.
#
# This file is the one place that decides what an application can reach. The
# claim in docs/03-security.md is only true if this file is correct, so the
# behaviour here is covered by tests/sandbox-test.sh, which inspects the real
# argument list handed to bubblewrap.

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

caps_init() {
  local id="$1" f
  f="$(caps_file "${id}")"
  if [[ -f "${f}" ]]; then return 0; fi

  mkdir -p "$(caps_dir)"
  local cap
  {
    printf '# AIO sandbox capabilities for %s\n' "${id}"
    printf '# 1 = allowed, 0 = denied. Edited by: aio sandbox %s\n' "${id}"
    local n
    for n in $(sandbox_cap_names); do
      printf '%s=%s\n' "${n}" "$(sandbox_cap_default "${n}")"
    done
  } >"${f}"

  # Seed from the shipped defaults when a config file exists.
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
      key="$(printf '%s' "${key}" | tr -d '[:space:]')"
      val="$(printf '%s' "${val}" | tr -d '[:space:]')"
      val="${val%%#*}"
      [[ -n "${key}" && -n "${val}" ]] && caps_set "${id}" "${key}" "${val}"
    done <"${defaults}"
  fi
}

# caps_get <id> <cap> -> 0 or 1
caps_get() {
  local id="$1" cap="$2" f value
  f="$(caps_file "${id}")"
  if [[ -f "${f}" ]]; then
    # No `head` here on purpose: piping into `head` gives the writer SIGPIPE,
    # and under `set -o pipefail` that fails the whole command substitution.
    value="$(sed -n "s/^${cap}=\([01]\)$/\1/p" "${f}" || true)"
    value="${value%%$'\n'*}"
    if [[ -n "${value}" ]]; then printf '%s' "${value}"; return 0; fi
  fi
  sandbox_cap_default "${cap}"
}

# caps_set <id> <cap> <0|1>
caps_set() {
  local id="$1" cap="$2" value="$3" f names
  f="$(caps_file "${id}")"

  # Capture first: piping into `grep -q` under `set -o pipefail` is racy,
  # because grep exits before the writer finishes.
  names="$(sandbox_cap_names)"
  if ! grep -qx -- "${cap}" <<<"${names}"; then
    return 1
  fi

  mkdir -p "$(caps_dir)"
  if [[ ! -f "${f}" ]]; then
    {
      printf '# AIO sandbox capabilities for %s\n' "${id}"
      local n
      for n in $(sandbox_cap_names); do printf '%s=%s\n' "${n}" "$(sandbox_cap_default "${n}")"; done
    } >"${f}"
  fi

  if [[ "${value}" == "1" || "${value}" == "0" ]]; then
    if grep -q "^${cap}=" "${f}"; then
      sed -i "s/^${cap}=.*/${cap}=${value}/" "${f}"
    else
      printf '%s=%s\n' "${cap}" "${value}" >>"${f}"
    fi
  fi
  return 0
}

caps_set_all() {
  local id="$1" value="$2" cap
  for cap in $(sandbox_cap_names); do
    caps_set "${id}" "${cap}" "${value}"
  done
}

caps_forget() {
  rm -f -- "$(caps_file "$1")"
}

# --- bubblewrap argument construction --------------------------------------
#
# Prints one argument per line. The caller must read this into an array with
# mapfile, never with word splitting: paths can contain spaces.

# bwrap_args <id> <prefix> <mode>
bwrap_args() {
  local id="$1" prefix="$2" mode="${3:-default}"

  # A disabled sandbox prints nothing; the caller then runs the app directly.
  [[ "${mode}" == "off" ]] && return 0

  local runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

  # Filesystem: the system is readable, nothing else is.
  printf '%s\n' --ro-bind /usr /usr
  printf '%s\n' --ro-bind /etc /etc
  [[ -d /opt ]] && printf '%s\n' --ro-bind /opt /opt
  printf '%s\n' --dev /dev
  printf '%s\n' --proc /proc
  printf '%s\n' --tmpfs /tmp
  printf '%s\n' --tmpfs /var/tmp

  # One private root per application. Nothing the app does can be seen by
  # another application, whatever its ecosystem.
  if [[ -n "${prefix}" && -d "${prefix}" ]]; then
    printf '%s\n' --bind "${prefix}" "${prefix}"
  fi

  # The session runtime directory carries the Wayland socket and PipeWire.
  # It is bound because without it no graphical application can start at all,
  # and it contains no user data beyond sockets.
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
  if [[ "$(caps_get "${id}" network)" != "1" ]]; then
    printf '%s\n' --unshare-net
  fi

  # The home directory is invisible unless granted.
  if [[ "$(caps_get "${id}" home)" == "1" ]]; then
    printf '%s\n' --bind "${HOME}" "${HOME}"
  fi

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
  [[ "$(caps_get "${id}" gpu)" == "1" ]] && [[ -d /dev/dri ]] && \
    printf '%s\n' --dev-bind /dev/dri /dev/dri
  [[ "$(caps_get "${id}" audio)" == "1" ]] && [[ -d /dev/snd ]] && \
    printf '%s\n' --dev-bind /dev/snd /dev/snd
  [[ "$(caps_get "${id}" usb)" == "1" ]] && ls /dev/bus/usb/*/* >/dev/null 2>&1 && \
    printf '%s\n' --dev-bind /dev/bus/usb /dev/bus/usb

  # ntsync lets Wine use the kernel's Windows synchronisation primitives.
  # It is a character device, so it must be granted explicitly or Wine falls
  # back to slower userspace emulation.
  [[ -e /dev/ntsync ]] && printf '%s\n' --dev-bind /dev/ntsync /dev/ntsync
}

# sandbox_summary <id> -> human readable lines, used by perms and doctor.
sandbox_summary() {
  local id="$1" cap
  for cap in $(sandbox_cap_names); do
    if [[ "$(caps_get "${id}" "${cap}")" == "1" ]]; then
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
