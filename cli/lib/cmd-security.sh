#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- security front-ends: sandbox, perms, audit.
#
# The capability store and the bubblewrap construction live in sandbox.sh.
# This file only presents and edits them.

cmd_sandbox() {
  [[ $# -ge 1 ]] || die "sandbox needs an application id" \
    "aio sandbox <id> [--allow X] [--deny X] [--off] [--on]"

  local id; id="$(registry_find_by_name "$1")"
  [[ -n "${id}" ]] || die "'$1' is not installed" "aio apps"
  shift

  caps_init "${id}"

  if [[ $# -eq 0 ]]; then
    sandbox_show "${id}"
    return 0
  fi

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --allow)
        [[ $# -ge 2 ]] || die "--allow needs a capability" "known: $(sandbox_cap_names | tr '\n' ' ')"
        sandbox_grant "${id}" "$2" 1; shift 2 ;;
      --deny)
        [[ $# -ge 2 ]] || die "--deny needs a capability" "known: $(sandbox_cap_names | tr '\n' ' ')"
        sandbox_grant "${id}" "$2" 0; shift 2 ;;
      --none)
        caps_set_all "${id}" 0
        audit "sandbox.change" "${id}" "all capabilities denied"
        ok "All capabilities denied for ${id}."
        shift ;;
      --off)
        sandbox_set_mode "${id}" off; shift ;;
      --on)
        sandbox_set_mode "${id}" default; shift ;;
      --reset)
        caps_forget "${id}"; caps_init "${id}"
        ok "Capabilities reset to the defaults for ${id}."
        audit "sandbox.reset" "${id}" ""
        shift ;;
      *) die "unknown sandbox option '$1'" "try --allow, --deny, --none, --off, --on, --reset" ;;
    esac
  done

  sandbox_show "${id}"
}

sandbox_show() {
  local id="$1" name sandbox
  name="$(registry_field "${id}" name)"
  sandbox="$(registry_field "${id}" sandbox)"

  printf '%s%s%s\n' "${C_BOLD}" "${name}" "${C_RESET}"

  if [[ "${sandbox}" == "off" ]]; then
    printf '\n'
    warn "The sandbox is DISABLED for this application."
    hint "It can reach your home directory, the network and every device."
    hint "Re-enable it with: aio sandbox ${id} --on"
    return 0
  fi

  caps_load "${id}"

  printf '\n'
  local cap
  while IFS= read -r cap; do
    if [[ "${AIO_CAPS[${cap}]:-0}" == "1" ]]; then
      printf '  %-12s %sallowed%s\n' "${cap}" "${C_GREEN}" "${C_RESET}"
    else
      printf '  %-12s %sdenied%s\n' "${cap}" "${C_RED}" "${C_RESET}"
    fi
  done < <(sandbox_cap_names)

  printf '\n'
  hint "Change: aio sandbox ${id} --allow network"
  hint "Explain: aio perms ${id}"
}

sandbox_grant() {
  local id="$1" cap="$2" value="$3" names
  names="$(sandbox_cap_names)"

  if [[ "${cap}" == "all" ]]; then
    caps_set_all "${id}" "${value}"
  elif grep -qx -- "${cap}" <<<"${names}"; then
    # Input monitoring is never grantable outside developer mode.
    if [[ "${cap}" == "input" && "${value}" == "1" ]]; then
      if [[ ! -f "$(aio_state_dir)/dev-mode" ]]; then
        die "input monitoring cannot be granted" \
          "it requires developer mode: aio dev on"
      fi
    fi
    caps_set "${id}" "${cap}" "${value}"
  else
    die "unknown capability '${cap}'" \
      "known: $(printf '%s' "${names}" | tr '\n' ' ')"
  fi

  audit "sandbox.change" "${id}" "cap=${cap} value=${value}"
  if [[ "${value}" == "1" ]]; then
    ok "Granted ${cap} to ${id}."
  else
    ok "Denied ${cap} for ${id}."
  fi
}

sandbox_set_mode() {
  local id="$1" mode="$2" line name source exec_ prefix icon version
  line="$(registry_get "${id}")"
  [[ -n "${line}" ]] || die "not found: ${id}"

  name="$(_json_field "${line}" name)"
  source="$(_json_field "${line}" source)"
  exec_="$(_json_field "${line}" exec)"
  prefix="$(_json_field "${line}" prefix)"
  icon="$(_json_field "${line}" icon)"
  version="$(_json_field "${line}" version)"

  registry_add "${id}" "${name}" "${source}" "${exec_}" "${prefix}" "${icon}" "${version}" "${mode}"
  audit "sandbox.mode" "${id}" "${mode}"

  if [[ "${mode}" == "off" ]]; then
    warn "Sandbox DISABLED for ${id}. This is recorded in the audit log."
  else
    ok "Sandbox enabled for ${id}."
  fi
}

# --- permissions page -----------------------------------------------------

cmd_perms() {
  [[ $# -ge 1 ]] || die "perms needs an application id" "aio perms <id>"

  local id; id="$(registry_find_by_name "$1")"
  [[ -n "${id}" ]] || die "'$1' is not installed" "aio apps"
  caps_init "${id}"

  local name source sandbox
  name="$(registry_field "${id}" name)"
  source="$(registry_field "${id}" source)"
  sandbox="$(registry_field "${id}" sandbox)"

  printf '%s%s%s\n' "${C_BOLD}" "${name}" "${C_RESET}"
  printf '%sEverything this application can and cannot reach.%s\n\n' "${C_DIM}" "${C_RESET}"

  caps_load "${id}"

  # Read from the loaded array: calling caps_get through $() would fork once per
  # line, which is slow enough to be noticeable on Windows.
  local v_home v_net v_cam v_mic v_scr v_usb
  [[ "${AIO_CAPS[home]:-0}"       == "1" ]] && v_home=yes || v_home=no
  [[ "${AIO_CAPS[network]:-0}"    == "1" ]] && v_net=yes  || v_net=no
  [[ "${AIO_CAPS[camera]:-0}"     == "1" ]] && v_cam=yes  || v_cam=no
  [[ "${AIO_CAPS[microphone]:-0}" == "1" ]] && v_mic=yes  || v_mic=no
  [[ "${AIO_CAPS[screen]:-0}"     == "1" ]] && v_scr=yes  || v_scr=no
  [[ "${AIO_CAPS[usb]:-0}"        == "1" ]] && v_usb=yes  || v_usb=no

  local granted="${C_YELLOW}yes${C_RESET}"

  printf '  %-24s %s\n' "Its own environment"   "yes"
  printf '  %-24s %s\n' "System files"         "read only"
  printf '  %-24s %s\n' "Your home folder"     "$([[ "${v_home}" == "yes" ]] && printf '%s' "${granted}" || printf 'no')"
  printf '  %-24s %s\n' "Other applications"   "no"
  printf '  %-24s %s\n' "Network"              "$([[ "${v_net}" == "yes" ]] && printf '%s' "${granted}" || printf 'no')"
  printf '  %-24s %s\n' "Camera"               "$([[ "${v_cam}" == "yes" ]] && printf '%s' "${granted}" || printf 'no')"
  printf '  %-24s %s\n' "Microphone"           "$([[ "${v_mic}" == "yes" ]] && printf '%s' "${granted}" || printf 'no')"
  printf '  %-24s %s\n' "Screen recording"     "$([[ "${v_scr}" == "yes" ]] && printf '%s' "${granted}" || printf 'no')"
  printf '  %-24s %s\n' "Input monitoring"     "no, and not grantable"
  printf '  %-24s %s\n' "USB devices"          "$([[ "${v_usb}" == "yes" ]] && printf '%s' "${granted}" || printf 'no')"
  printf '  %-24s %s\n' "System settings"      "read only"
  printf '  %-24s %s\n' "Installing software"  "requires your approval"

  case "${source}" in
    wine)    printf '  %-24s %s\n' "Windows environment" "isolated, this app only" ;;
    darling) printf '  %-24s %s\n' "macOS environment"   "isolated, this app only" ;;
  esac

  if [[ "${sandbox}" == "off" ]]; then
    printf '\n'
    warn "The sandbox is currently DISABLED. None of the above applies."
  fi

  printf '\n'
  hint "Change:  aio sandbox ${id} --allow <capability>"
  hint "History: aio audit ${id}"
}

# --- audit ----------------------------------------------------------------

cmd_audit() {
  local filter="${1:-}"
  local file
  file="$(aio_state_dir)/audit.log"

  if [[ ! -f "${file}" ]]; then
    hint "No audit events recorded yet."
    return 0
  fi

  if [[ -n "${filter}" ]]; then
    # Accept a friendly name as well as a registry id.
    local id
    id="$(registry_find_by_name "${filter}")"
    [[ -n "${id}" ]] && filter="${id}"

    if grep -q "\"app\":\"${filter}\"" "${file}"; then
      grep "\"app\":\"${filter}\"" "${file}"
    else
      hint "No events for '${filter}'."
    fi
    return 0
  fi

  tail -n 50 "${file}"
  printf '\n%sShowing the last 50 events. Full log: %s%s\n' "${C_DIM}" "${file}" "${C_RESET}"
}
