#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- diagnostics.

cmd_doctor() {
  if [[ $# -ge 1 && "$1" != "--strict" ]]; then
    doctor_app "$1"
  else
    doctor_system "$@"
  fi
}

doctor_system() {
  local strict=0
  [[ "${1:-}" == "--strict" ]] && strict=1

  printf '%sAIO system check%s\n\n' "${C_BOLD}" "${C_RESET}"

  local failures=0

  check() {
    local label="$1" status="$2" detail="${3:-}"
    local mark
    case "${status}" in
      ok)   mark="${C_GREEN}ok${C_RESET}" ;;
      warn) mark="${C_YELLOW}warn${C_RESET}" ;;
      bad)  mark="${C_RED}FAIL${C_RESET}"; failures=$((failures + 1)) ;;
    esac
    printf '  [%-4s] %-32s %s\n' "$(printf '%s' "${mark}")" "${label}" "${detail}"
  }

  # On a development machine (not an AIO install) a missing engine is expected,
  # so it is reported as a warning unless the caller asks for strict checks.
  local miss='warn'
  [[ "${strict}" -eq 1 ]] && miss='bad'

  # Base system
  if [[ -f /etc/os-release ]]; then
    check "operating system" ok "$(. /etc/os-release; printf '%s' "${PRETTY_NAME:-unknown}")"
  else
    check "operating system" warn "not an AIO/Arch system"
  fi

  check "kernel" ok "$(uname -r)"
  check "architecture" ok "$(uname -m)"

  if have pacman; then check "package manager" ok "pacman"; else check "package manager" "${miss}" "pacman missing"; fi
  if have bwrap; then check "sandbox" ok "bubblewrap"; else check "sandbox" warn "bubblewrap missing -- apps run unsandboxed"; fi
  if have zramctl; then
    local zram_out
    zram_out="$(zramctl 2>/dev/null || true)"
    if grep -q zram <<<"${zram_out}"; then
      check "compressed memory" ok "zram active"
    else
      check "compressed memory" warn "zram inactive"
    fi
  else
    check "compressed memory" warn "zram inactive"
  fi
  if command -v systemd-oomd >/dev/null 2>&1; then
    check "memory pressure daemon" ok "systemd-oomd"
  else
    check "memory pressure daemon" warn "systemd-oomd missing"
  fi

  # Engines
  local w
  if wine_available; then w="$(first_line wine --version)"; else w=""; fi
  if [[ -n "${w}" ]]; then check "windows engine" ok "${w}"; else
    check "windows engine" "${miss}" "wine not installed (aio install wine)"; fi

  if darling_available; then
    check "macOS engine" ok "$( "${AIO_DARLING_ROOT}/bin/darling" --version 2>/dev/null || printf 'darling' )"
  else
    check "macOS engine" "${miss}" "darling not installed (aio install darling)"
  fi

  if have jq; then check "registry parser" ok "jq"; else check "registry parser" warn "jq missing -- using fallback parser"; fi

  # Session
  local session="${XDG_SESSION_TYPE:-unknown}"
  case "${session}" in
    wayland) check "display server" ok "wayland" ;;
    x11)     check "display server" warn "X11 -- Wayland recommended" ;;
    *)       check "display server" warn "${session}" ;;
  esac

  # Registry
  local count
  count="$(registry_all | wc -l)"
  check "registered applications" ok "${count}"

  printf '\n'
  if [[ "${failures}" -eq 0 ]]; then
    ok "No blocking problems found."
    [[ "${strict}" -eq 0 ]] && hint "Run 'aio doctor --strict' to treat missing engines as failures."
    return 0
  fi
  err "${failures} problem(s) found. See messages above."
  return 1
}

doctor_app() {
  local query="$1"
  local id; id="$(registry_find_by_name "${query}")"
  [[ -n "${id}" ]] || die "'${query}' is not installed" "aio apps"

  local line name source exec_ prefix version sandbox installed
  line="$(registry_get "${id}")"
  name="$(_json_field "${line}" name)"
  source="$(_json_field "${line}" source)"
  exec_="$(_json_field "${line}" exec)"
  prefix="$(_json_field "${line}" prefix)"
  version="$(_json_field "${line}" version)"
  sandbox="$(_json_field "${line}" sandbox)"
  installed="$(_json_field "${line}" installed)"

  printf '%s%s%s  (%s)\n\n' "${C_BOLD}" "${name}" "${C_RESET}" "${id}"
  printf '  source      %s\n' "$(source_tag "${source}")"
  printf '  version     %s\n' "${version:-unknown}"
  printf '  installed   %s\n' "${installed}"
  printf '  sandbox     %s\n' "${sandbox}"
  printf '  prefix      %s\n' "${prefix:-<none>}"
  printf '  launch      %s\n' "${exec_:-<none>}"
  printf '\n'

  # Engine health
  case "${source}" in
    wine)
      if wine_available; then ok "  Windows engine is available."; else
        err "  Windows engine is missing."; hint "  Fix: aio install wine"; fi
      if [[ -n "${prefix}" && -d "${prefix}" ]]; then
        local size
        size="$(du -sh "${prefix}" 2>/dev/null | cut -f1)"
        ok "  Environment present (${size})."
      else
        err "  Environment directory is missing: ${prefix}"
      fi
      if [[ -f "${exec_}" ]]; then
        ok "  Launch target exists."
      else
        warn "  No launch target registered."
      fi
      ;;
    darling)
      if darling_available; then ok "  macOS engine is available."; else
        err "  macOS engine is missing."; hint "  Fix: aio install darling"; fi
      if is_app_bundle "${prefix}"; then
        local exe
        exe="$(bundle_executable "${prefix}")"
        if [[ -n "${exe}" ]]; then
          ok "  Bundle executable: $(basename "${exe}")"
        else
          warn "  Bundle has no executable in Contents/MacOS."
        fi
        local min
        min="$(plist_value "${prefix}/Contents/Info.plist" LSMinimumSystemVersion)"
        [[ -n "${min}" ]] && info "  Requires macOS ${min} or later (emulated as 11.0+)."
      fi
      ;;
    native)
      if [[ -x "${exec_}" ]]; then ok "  Executable present and runnable."; else
        err "  Executable missing or not executable: ${exec_}"; fi
      ;;
  esac

  # Failure classes we know about.
  printf '\n'
  case "$(lower "${name}")" in
    *valorant*|*fortnite*|*"rainbow six"*|*destiny*|*"apex legends"*|*pubg*)
      warn "  This title uses kernel-level anti-cheat."
      hint "  A Windows kernel driver cannot run under AIO. It will not work, by design."
      ;;
    *photoshop*|*illustrator*|*"after effects"*)
      info "  Adobe applications usually install but may need GPU acceleration disabled."
      hint "  Try: aio run ${id} -- --disable-gpu"
      ;;
    *)
      info "  No known incompatibility for this application."
      ;;
  esac

  printf '\n'
  hint "Recent activity:"
  if [[ -f "$(aio_state_dir)/audit.log" ]]; then
    grep "\"app\":\"${id}\"" "$(aio_state_dir)/audit.log" 2>/dev/null | tail -n 5 | sed 's/^/  /' || true
  else
    info "  (no audit log yet)"
  fi
}
