#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- security front-ends: sandbox, perms, audit.

declare -A SANDBOX_CAPS=(
  [network]=0 [home]=0 [camera]=0 [microphone]=0 [screen]=0
  [usb]=0 [gpu]=1 [clipboard]=1 [audio]=1 [input]=0
)

cmd_sandbox() {
  [[ $# -ge 1 ]] || die "sandbox needs an application id" "aio sandbox <id> [--allow X] [--deny X]"

  local id; id="$(registry_find_by_name "$1")"
  [[ -n "${id}" ]] || die "'$1' is not installed" "aio apps"
  shift

  if [[ $# -eq 0 ]]; then
    sandbox_show "${id}"
    return
  fi

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --allow) sandbox_set "${id}" "$2" 1; shift 2 ;;
      --deny)  sandbox_set "${id}" "$2" 0; shift 2 ;;
      --none)  sandbox_set "${id}" all 0; shift ;;
      --off)   sandbox_set_mode "${id}" off; shift ;;
      --on)    sandbox_set_mode "${id}" default; shift ;;
      *) die "unknown sandbox option '$1'" "try --allow, --deny, --off, --on" ;;
    esac
  done

  sandbox_show "${id}"
}

sandbox_show() {
  local id="$1" sandbox
  sandbox="$(registry_field "${id}" sandbox)"

  printf '%s%s%s\n' "${C_BOLD}" "${id}" "${C_RESET}"
  if [[ "${sandbox}" == "off" ]]; then
    warn "  Sandbox is DISABLED for this application."
    hint "  Re-enable with: aio sandbox ${id} --on"
    return
  fi

  printf '  Mode: %s\n' "${sandbox}"
  local cap
  for cap in "${!SANDBOX_CAPS[@]}"; do
    local state="${SANDBOX_CAPS[${cap}]}"
    if [[ "${state}" == "1" ]]; then
      printf '  %-12s %sallowed%s\n' "${cap}" "${C_GREEN}" "${C_RESET}"
    else
      printf '  %-12s %sdenied%s\n' "${cap}" "${C_RED}" "${C_RESET}"
    fi
  done | sort
}

sandbox_set() {
  local id="$1" cap="$2" value="$3"
  if [[ "${cap}" == "all" ]]; then
    local k
    for k in "${!SANDBOX_CAPS[@]}"; do SANDBOX_CAPS[${k}]=${value}; done
  else
    [[ -n "${SANDBOX_CAPS[${cap}]+x}" ]] \
      || die "unknown capability '${cap}'" "known: ${!SANDBOX_CAPS[*]}"
    SANDBOX_CAPS[${cap}]="${value}"
  fi
  audit "sandbox.change" "${id}" "cap=${cap} value=${value}"
}

sandbox_set_mode() {
  local id="$1" mode="$2"
  local line name source exec_ prefix icon version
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
}

# --- permissions page -----------------------------------------------------

cmd_perms() {
  [[ $# -ge 1 ]] || die "perms needs an application id" "aio perms <id>"

  local id; id="$(registry_find_by_name "$1")"
  [[ -n "${id}" ]] || die "'$1' is not installed" "aio apps"

  local name source
  name="$(registry_field "${id}" name)"
  source="$(registry_field "${id}" source)"

  printf '%s%s -- permissions%s\n' "${C_BOLD}" "${name}" "${C_RESET}"
  printf '%sEverything this application can and cannot touch.%s\n\n' "${C_DIM}" "${C_RESET}"

  printf '  %-22s %s\n' "Files"            "only its own environment"
  printf '  %-22s %s\n' "Other applications" "not visible"
  printf '  %-22s %s\n' "Your home folder"  "not visible"
  printf '  %-22s %s\n' "Network"           "ask each session"
  printf '  %-22s %s\n' "Camera"            "denied"
  printf '  %-22s %s\n' "Microphone"        "denied"
  printf '  %-22s %s\n' "Screen recording"  "denied"
  printf '  %-22s %s\n' "Input monitoring"  "denied, permanently"
  printf '  %-22s %s\n' "USB devices"       "ask each time"
  printf '  %-22s %s\n' "System settings"   "read only"
  printf '  %-22s %s\n' "Installing software" "requires your explicit approval"
  if [[ "${source}" == "wine" ]]; then
    printf '  %-22s %s\n' "Windows environment" "isolated, this app only"
  elif [[ "${source}" == "darling" ]]; then
    printf '  %-22s %s\n' "macOS environment"   "isolated, this app only"
  fi

  printf '\n'
  hint "Grants are recorded and revoked with: aio audit ${id}"
  hint "Change them with:                    aio sandbox ${id} --allow network"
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
