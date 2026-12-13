#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- run and listing commands.

# Resolve any user input to a registry id.
resolve_app() {
  local input="$1"

  # A path on disk is not a registry id.
  if [[ -e "${input}" ]]; then
    printf '%s' "${input}"; return 0
  fi

  local id
  id="$(registry_find_by_name "${input}")"
  if [[ -n "${id}" ]]; then
    printf '%s' "${id}"; return 0
  fi
  return 1
}

cmd_run() {
  [[ $# -ge 1 ]] || die "run needs a target" "aio run <id> or aio run <file>"

  local target="$1"; shift || true
  local -a extra=()
  [[ $# -gt 0 ]] && extra=("$@")

  if [[ -e "${target}" ]]; then
    run_path "${target}" "${extra[@]+"${extra[@]}"}"
    return
  fi

  local id
  id="$(registry_find_by_name "${target}")"
  [[ -n "${id}" ]] || die "'${target}' is not installed and is not a file" "aio apps"

  local source exec_ prefix sandbox
  source="$(registry_field "${id}" source)"
  exec_="$(registry_field "${id}" exec)"
  prefix="$(registry_field "${id}" prefix)"
  sandbox="$(registry_field "${id}" sandbox)"

  [[ -n "${exec_}" ]] || die "'${id}' has no launch target" \
    "It is registered as a prefix only. aio doctor ${id}"

  step "Launching ${id} (${source})"
  audit "app.run" "${id}" "${source}"

  # Make sure the capability file exists before the sandbox reads it.
  caps_init "${id}"

  case "${source}" in
    wine)    launch_wine "${exec_}" "${prefix}" "${sandbox}" "${id}" "${extra[@]+"${extra[@]}"}" ;;
    darling) launch_darling "${exec_}" "${prefix}" "${sandbox}" "${id}" "${extra[@]+"${extra[@]}"}" ;;
    *)       launch_native "${exec_}" "${sandbox}" "${id}" "${extra[@]+"${extra[@]}"}" ;;
  esac
}

run_path() {
  local path="$1"; shift || true
  local -a extra=("$@")
  local engine
  engine="$(engine_for_file "${path}")"

  case "${engine}" in
    wine)
      wine_available || die "Windows engine not installed" "aio install wine"
      local prefix id
      id="$(slug "$(basename "${path}")")"
      prefix="$(wine_prefix_create "${id}")"
      caps_init "${id}"
      launch_wine "$(wine_path "${prefix}" "${path}")" "${prefix}" default "${id}" \
        "${extra[@]+"${extra[@]}"}"
      ;;
    darling)
      darling_available || die "macOS engine not installed" "aio install darling"
      if is_app_bundle "${path}"; then
        local exe id
        exe="$(bundle_executable "${path}")"
        id="$(slug "$(bundle_name "${path}")")"
        caps_init "${id}"
        launch_darling "${exe}" "${path}" default "${id}" \
          "${extra[@]+"${extra[@]}"}"
      else
        die "'${path}' is not a macOS application bundle" "use aio install for .dmg/.pkg"
      fi
      ;;
    *)
      launch_native "${path}" default "adhoc-$(slug "$(basename "${path}")")" \
        "${extra[@]+"${extra[@]}"}"
      ;;
  esac
}

# --- launchers ------------------------------------------------------------

# Build the final argument list into the global array BWRAP_ARGS.
# Reads one argument per line so paths with spaces survive intact.
build_bwrap_args() {
  local id="$1" prefix="$2" mode="$3"
  BWRAP_ARGS=()
  local line
  while IFS= read -r line; do
    [[ -n "${line}" ]] && BWRAP_ARGS+=("${line}")
  done < <(bwrap_args "${id}" "${prefix}" "${mode}")
}

# run_sandboxed <id> <prefix> <mode> <command...>
run_sandboxed() {
  local id="$1" prefix="$2" mode="$3"; shift 3

  if [[ "${mode}" == "off" ]] || ! have bwrap; then
    [[ "${mode}" != "off" ]] && warn "bubblewrap is not installed -- running unsandboxed"
    audit "sandbox.bypass" "${id}" "mode=${mode} bwrap=$(have bwrap && printf yes || printf no)"
    "$@"
    return $?
  fi

  build_bwrap_args "${id}" "${prefix}" "${mode}"
  audit "sandbox.run" "${id}" "caps=$(sandbox_summary "${id}" | tr '\n' ',' )"
  exec bwrap "${BWRAP_ARGS[@]}" "$@"
}

launch_native() {
  local exe="$1" sandbox="$2" id="$3"; shift 3 || true
  local -a extra=("$@")
  local -a cmd=("${exe}" "${extra[@]+"${extra[@]}"}")
  run_sandboxed "${id}" "$(dirname -- "${exe}")" "${sandbox}" "${cmd[@]}"
}

launch_wine() {
  local exe="$1" prefix="$2" sandbox="$3" id="$4"; shift 4 || true
  local -a extra=("$@")

  have wine || die "wine is not installed" "aio install wine"

  # The registry stores the Windows-side path; translate it for this prefix.
  local wine_target="${exe}"
  if [[ "${exe}" != *:* ]]; then
    wine_target="$(wine_path "${prefix}" "${exe}")"
  fi

  if [[ "${sandbox}" == "off" ]] || ! have bwrap; then
    [[ "${sandbox}" != "off" ]] && warn "bubblewrap is not installed -- running unsandboxed"
    audit "sandbox.bypass" "${id}" "mode=${sandbox}"
    WINEPREFIX="${prefix}" WINEARCH=win64 WINEDEBUG=-all \
      exec wine "${wine_target}" "${extra[@]+"${extra[@]}"}"
  fi

  build_bwrap_args "${id}" "${prefix}" "${sandbox}"
  audit "sandbox.run" "${id}" "wine"
  exec bwrap "${BWRAP_ARGS[@]}" \
    --setenv WINEPREFIX "${prefix}" \
    --setenv WINEARCH win64 \
    --setenv WINEDEBUG -all \
    wine "${wine_target}" "${extra[@]+"${extra[@]}"}"
}

launch_darling() {
  local exe="$1" bundle="$2" sandbox="$3" id="$4"; shift 4 || true
  local -a extra=("$@")

  darling_available || die "macOS engine is not installed" "aio install darling"

  local darling_bin
  darling_bin="$(command -v darling || printf '%s' "${AIO_DARLING_ROOT}/bin/darling")"

  if [[ "${sandbox}" == "off" ]] || ! have bwrap; then
    [[ "${sandbox}" != "off" ]] && warn "bubblewrap is not installed -- running unsandboxed"
    audit "sandbox.bypass" "${id}" "mode=${sandbox}"
    exec "${darling_bin}" "${exe}" "${extra[@]+"${extra[@]}"}"
  fi

  build_bwrap_args "${id}" "${bundle}" "${sandbox}"
  audit "sandbox.run" "${id}" "darling"
  exec bwrap "${BWRAP_ARGS[@]}" \
    --setenv AIO_EXEC "${exe}" \
    "${darling_bin}" "${exe}" "${extra[@]+"${extra[@]}"}"
}

# --- listing --------------------------------------------------------------

cmd_apps() {
  local filter="${1:-}"
  local line id name source version count=0

  printf '%s%-24s %-30s %-9s %s%s\n' \
    "${C_BOLD}" "ID" "NAME" "SOURCE" "VERSION" "${C_RESET}"
  printf '%s%s%s\n' "${C_DIM}" \
    "$(printf '%.0s-' {1..80})" "${C_RESET}"

  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    id="$(_json_field "${line}" id)"
    name="$(_json_field "${line}" name)"
    source="$(_json_field "${line}" source)"
    version="$(_json_field "${line}" version)"

    if [[ -n "${filter}" ]]; then
      [[ "$(lower "${id}")" == *"$(lower "${filter}")"* ||
         "$(lower "${name}")" == *"$(lower "${filter}")"* ]] || continue
    fi

    printf '%-24s %-30.30s ' "${id}" "${name}"
    source_tag "${source}"
    printf ' %s\n' "${version}"
    count=$((count + 1))
  done < <(registry_all)

  if [[ "${count}" -eq 0 ]]; then
    hint "No applications registered yet."
    hint "Try: aio install /path/to/app.exe"
  else
    printf '\n%s%d application(s)%s\n' "${C_DIM}" "${count}" "${C_RESET}"
  fi
}

cmd_search() {
  [[ $# -ge 1 ]] || die "search needs a query" "aio search blender"

  local query="$1"
  step "Installed applications matching '${query}'"
  cmd_apps "${query}"

  if have pacman; then
    step "Packages in the repositories"
    pacman -Ss "${query}" 2>/dev/null | head -n 20 || true
  fi

  if [[ -f /usr/share/aio/compat.db.json ]]; then
    step "Known Windows and macOS software"
    if have jq; then
      jq -r --arg q "$(lower "${query}")" \
        '.[] | select(.app|ascii_downcase|contains($q)) | "  \(.app)  [\(.rating)]  \(.source)"' \
        /usr/share/aio/compat.db.json 2>/dev/null | head -n 20 || true
    else
      grep -i "${query}" /usr/share/aio/compat.db.json 2>/dev/null | head -n 10 || true
    fi
  fi
}
