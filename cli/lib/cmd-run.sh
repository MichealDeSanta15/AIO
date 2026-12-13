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

  case "${source}" in
    wine)    launch_wine "${exec_}" "${prefix}" "${sandbox}" "${extra[@]+"${extra[@]}"}" ;;
    darling) launch_darling "${exec_}" "${prefix}" "${sandbox}" "${extra[@]+"${extra[@]}"}" ;;
    *)       launch_native "${exec_}" "${sandbox}" "${extra[@]+"${extra[@]}"}" ;;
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
      launch_wine "$(wine_path "${prefix}" "${path}")" "${prefix}" default "${extra[@]+"${extra[@]}"}"
      ;;
    darling)
      darling_available || die "macOS engine not installed" "aio install darling"
      if is_app_bundle "${path}"; then
        local exe
        exe="$(bundle_executable "${path}")"
        launch_darling "${exe}" "${path}" default "${extra[@]+"${extra[@]}"}"
      else
        die "'${path}' is not a macOS application bundle" "use aio install for .dmg/.pkg"
      fi
      ;;
    *)
      launch_native "${path}" default "${extra[@]+"${extra[@]}"}"
      ;;
  esac
}

# --- launchers ------------------------------------------------------------

# Common bwrap arguments for an app that is allowed a display.
_bwrap_display() {
  printf '%s\0' \
    --ro-bind /usr /usr \
    --ro-bind /etc /etc \
    --dev /dev \
    --proc /proc \
    --tmpfs /tmp \
    --unshare-user --unshare-ipc --unshare-uts --unshare-cgroup \
    --die-with-parent
}

launch_native() {
  local exe="$1" sandbox="$2"; shift 2 || true
  local -a extra=("$@")

  if [[ "${sandbox}" == "off" ]] || ! have bwrap; then
    exec "${exe}" "${extra[@]+"${extra[@]}"}"
  fi

  local -a bargs=()
  mapfile -d '' -t bargs < <(_bwrap_display)
  exec bwrap "${bargs[@]}" "${exe}" "${extra[@]+"${extra[@]}"}"
}

launch_wine() {
  local exe="$1" prefix="$2" sandbox="$3"; shift 3 || true
  local -a extra=("$@")

  if ! have wine; then die "wine is not installed" "aio install wine"; fi

  if [[ "${sandbox}" == "off" ]] || ! have bwrap; then
    WINEPREFIX="${prefix}" WINEARCH=win64 WINEDEBUG=-all \
      exec wine "${exe}" "${extra[@]+"${extra[@]}"}"
  fi

  local -a bargs=()
  mapfile -d '' -t bargs < <(_bwrap_display)
  exec bwrap \
    "${bargs[@]}" \
    --bind "${prefix}" "${prefix}" \
    --setenv WINEPREFIX "${prefix}" \
    --setenv WINEARCH win64 \
    --setenv WINEDEBUG -all \
    --setenv DISPLAY "${DISPLAY:-:0}" \
    --setenv WAYLAND_DISPLAY "${WAYLAND_DISPLAY:-}" \
    --setenv XDG_RUNTIME_DIR "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" \
    --setenv PULSE_SERVER "${PULSE_SERVER:-}" \
    wine "${exe}" "${extra[@]+"${extra[@]}"}"
}

launch_darling() {
  local exe="$1" bundle="$2" sandbox="$3"; shift 3 || true
  local -a extra=("$@")

  if ! darling_available; then die "macOS engine not installed" "aio install darling"; fi

  local darling_bin
  darling_bin="$(command -v darling || printf '%s' "${AIO_DARLING_ROOT}/bin/darling")"

  if [[ "${sandbox}" == "off" ]] || ! have bwrap; then
    exec "${darling_bin}" "${exe}" "${extra[@]+"${extra[@]}"}"
  fi

  local -a bargs=()
  mapfile -d '' -t bargs < <(_bwrap_display)
  exec bwrap \
    "${bargs[@]}" \
    --bind "${bundle}" "${bundle}" \
    --setenv DISPLAY "${DISPLAY:-:0}" \
    --setenv WAYLAND_DISPLAY "${WAYLAND_DISPLAY:-}" \
    --setenv XDG_RUNTIME_DIR "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" \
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
        /usr/share/aio/compat.db.json 2>/dev/null | head -n 20
    else
      grep -i "${query}" /usr/share/aio/compat.db.json 2>/dev/null | head -n 10
    fi
  fi
}
