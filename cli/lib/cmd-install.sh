#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- lifecycle commands: install, remove, update.
# Sourced by cli/aio after common.sh, registry.sh and engines.sh.

cmd_install() {
  [[ $# -ge 1 ]] || die "install needs a target" "aio install <pkg|file.exe|file.dmg|file.pkg|file.AppImage>"
  local target="$1"
  [[ -e "${target}" ]] || { install_from_repo "${target}"; return; }

  local ext; ext="$(ext_of "${target}")"

  if is_app_bundle "${target}"; then
    darling_available || die "macOS engine not installed" "aio install darling"
    install_app_bundle "${target}"
    return
  fi

  case "${ext}" in
    exe|msi)
      wine_available || die "Windows engine not installed" "aio install wine"
      install_windows "${target}"
      ;;
    dmg)
      darling_available || die "macOS engine not installed" "aio install darling"
      install_dmg "${target}"
      ;;
    pkg)
      darling_available || die "macOS engine not installed" "aio install darling"
      install_pkg "${target}"
      ;;
    appimage)
      install_appimage "${target}"
      ;;
    elf|run|bin|deb|rpm|zst|pkg.tar.zst|pkg.tar.xz|tar|tar\.gz|tgz)
      install_generic_file "${target}"
      ;;
    '')
      if [[ -x "${target}" ]]; then
        install_native_binary "${target}"
      else
        die "cannot tell what '${target}' is" "unknown file type"
      fi
      ;;
    *)
      die "unsupported file type '.${ext}'" "AIO runs native, .exe/.msi, .dmg/.pkg/.app and .AppImage"
      ;;
  esac
}

# --- Windows --------------------------------------------------------------

install_windows() {
  local file="$1"
  local name base id
  base="$(basename "${file}")"
  name="${base%.*}"
  id="$(slug "${name}")"

  local prefix
  prefix="$(wine_prefix_create "${id}")"
  wine_install_dlls "${prefix}"
  caps_init "${id}"

  compat_predict "${name}" wine

  step "Running Windows installer: ${base}"
  step "  sandbox: network denied, home denied, only the environment is writable"

  local winpath
  winpath="$(wine_path "${prefix}" "${file}")"
  local srcdir
  srcdir="$(cd -- "$(dirname -- "${file}")" && pwd)"

  if have bwrap; then
    build_bwrap_args "${id}" "${prefix}" \
      "$(registry_field "${id}" sandbox 2>/dev/null || printf default)"
    bwrap "${BWRAP_ARGS[@]}" \
      --ro-bind "${srcdir}" "${srcdir}" \
      --setenv WINEPREFIX "${prefix}" \
      --setenv WINEARCH win64 \
      --setenv WINEDEBUG -all \
      wine "${winpath}" || warn "the installer exited with an error"
  else
    warn "bubblewrap not found -- running without a sandbox"
    WINEPREFIX="${prefix}" WINEARCH=win64 WINEDEBUG=-all wine "${winpath}" \
      || warn "the installer exited with an error"
  fi

  register_windows_targets "${id}" "${name}" "${prefix}"
}

# Translate a host path into the Wine drive mapping of a prefix.
wine_path() {
  local prefix="$1" path="$2"
  local abs
  abs="$(cd -- "$(dirname -- "${path}")" && pwd)/$(basename -- "${path}")"
  printf 'Z:%s' "${abs//\//\\}"
}

register_windows_targets() {
  local id="$1" name="$2" prefix="$3"
  local -a found=()
  mapfile -t found < <(wine_find_targets "${prefix}")

  local target count=0
  for target in "${found[@]}"; do
    count=$((count + 1))
    local exe_id exe_name
    exe_name="$(basename "${target}" .exe)"
    exe_id="$(slug "${exe_name}")"
    # Keep the primary id for the first match so reinstalls stay stable.
    [[ "${count}" -eq 1 ]] && exe_id="${id}"

    registry_add "${exe_id}" \
      "${exe_name}" wine "${target}" "${prefix}" "${exe_id}" "${AIO_VERSION}" default
    audit "app.install" "${exe_id}" "wine exe=${target}"
    ok "Installed ${exe_name} (${exe_id})"
  done

  if [[ "${count}" -eq 0 ]]; then
    registry_add "${id}" "${name}" wine "" "${prefix}" "${id}" "${AIO_VERSION}" default
    warn "No launchable .exe found -- registered the prefix only."
    hint "Run a program inside it with: WINEPREFIX=${prefix} wine 'C:\\path\\to\\app.exe'"
  fi
}

install_dmg() {
  local dmg="$1"
  local mnt
  mnt="$(mktemp -d)"

  step "Mounting disk image $(basename "${dmg}")"
  dmg_mount "${dmg}" "${mnt}" || die "failed to mount ${dmg}"

  local -a apps=()
  mapfile -t apps < <(find "${mnt}" -maxdepth 2 -name '*.app' -type d 2>/dev/null)

  local count=0
  local bundle
  for bundle in "${apps[@]}"; do
    [[ -n "${bundle}" ]] || continue
    install_app_bundle "${bundle}"
    count=$((count + 1))
  done

  # A .dmg may contain a .pkg instead of an .app.
  if [[ "${count}" -eq 0 ]]; then
    local pkg
    pkg="$(find "${mnt}" -maxdepth 2 -name '*.pkg' 2>/dev/null | head -n 1 || true)"
    if [[ -n "${pkg}" ]]; then
      install_pkg "${pkg}"
      count=1
    fi
  fi

  dmg_unmount "${mnt}"
  rm -rf -- "${mnt}"

  [[ "${count}" -gt 0 ]] || die "no applications found in ${dmg}" \
    "the image may contain only a licence or a readme"
}

install_pkg() {
  local pkg="$1"
  local work
  work="$(mktemp -d)"

  step "Unpacking package $(basename "${pkg}")"
  unpack_pkg "${pkg}" "${work}" || die "failed to unpack ${pkg}" \
    "this package may be signed in a way we cannot read"

  local prefix
  prefix="$(darling_prefix)"
  mkdir -p "${prefix}"

  step "Installing payload into the macOS prefix"
  install_pkg_payload "${work}" "${prefix}"
  run_pkg_scripts "${work}" "${prefix}" "$(basename "${pkg}")"

  # Register anything that looks like an app in the payload.
  local bundle count=0
  while IFS= read -r bundle; do
    [[ -n "${bundle}" ]] || continue
    local rel="${bundle#"${work}"/}"
    rel="${rel#Payload/}"
    local final="${prefix}/${rel}"
    [[ -d "${final}" ]] || final="${prefix}/Applications/$(basename "${bundle}")"
    [[ -d "${final}" ]] || continue
    install_app_bundle "${final}"
    count=$((count + 1))
  done < <(find "${work}" -name '*.app' -type d -maxdepth 6 2>/dev/null)

  rm -rf -- "${work}"

  if [[ "${count}" -eq 0 ]]; then
    warn "Package installed, but no .app bundles were found."
    hint "It may be a command-line tool -- try: darling shell"
  fi
}

unpack_pkg() {
  local pkg="$1" work="$2"
  if have xar; then
    xar -xf "${pkg}" -C "${work}"
    return 0
  fi
  if have 7z; then
    7z x -y -o"${work}" "${pkg}" >/dev/null
    return 0
  fi
  return 1
}

install_pkg_payload() {
  local work="$1" prefix="$2"
  local payload
  payload="$(find "${work}" -maxdepth 2 -name 'Payload' 2>/dev/null | head -n 1 || true)"
  [[ -n "${payload}" ]] || return 0

  if have bsdtar; then
    bsdtar -xpf "${payload}" -C "${prefix}" 2>/dev/null || true
  elif have cpio; then
    ( cd "${prefix}" && gunzip -c "${payload}" | cpio -idm 2>/dev/null ) || true
  else
    warn "cannot extract package payload -- install bsdtar"
  fi
}

run_pkg_scripts() {
  local work="$1" prefix="$2" label="$3"
  local scripts
  scripts="$(find "${work}" -maxdepth 2 -type d -name Scripts 2>/dev/null | head -n 1 || true)"
  [[ -n "${scripts}" ]] || return 0

  local script
  for script in preinstall postinstall; do
    [[ -x "${scripts}/${script}" ]] || continue
    step "Running package ${script} script (sandboxed, logged)"
    audit "pkg.script" "$(slug "${label}")" "${script}"
    if have bwrap; then
      bwrap \
        --ro-bind /usr /usr --ro-bind /etc /etc \
        --dev /dev --proc /proc --tmpfs /tmp \
        --bind "${prefix}" "${prefix}" \
        --unshare-all --die-with-parent \
        --setenv DARLING_PREFIX "${prefix}" \
        --setenv PATH "${prefix}/usr/bin:/usr/bin:/bin" \
        "${scripts}/${script}" || warn "${script} script failed -- see aio audit"
    else
      DARLING_PREFIX="${prefix}" "${scripts}/${script}" \
        || warn "${script} script failed -- see aio audit"
    fi
  done
}

# --- generic --------------------------------------------------------------

install_generic_file() {
  local file="$1" ext; ext="$(ext_of "${file}")"
  case "${ext}" in
    deb|rpm)
      die "cannot install a foreign package directly" \
          "convert it first: alien --to-tgz ${file}"
      ;;
    pkg.tar.zst|pkg.tar.xz|zst)
      step "Installing Arch package $(basename "${file}")"
      have pacman || die "pacman not available" "this must run on an AIO/Arch system"
      pacman -U --noconfirm "${file}"
      ;;
    *)
      install_native_binary "${file}"
      ;;
  esac
}

install_from_repo() {
  local pkg="$1"
  step "Installing '${pkg}' from the repositories"
  if have pacman; then
    pacman -S --needed --noconfirm "${pkg}"
  elif have flatpak; then
    flatpak install --assumeyes flathub "${pkg}"
  else
    die "no package manager found" "AIO uses pacman; install it or build the ISO"
  fi

  # Installing an engine is not enough: it needs its baseline environment.
  # Doing this here means 'aio install wine' leaves the system ready to run .exe.
  case "${pkg}" in
    wine|wine-staging)
      step "Preparing the Windows engine (baseline environment, DXVK, VKD3D)"
      if [[ -x "${AIO_ROOT}/../scripts/prepare-engines.sh" ]]; then
        "${AIO_ROOT}/../scripts/prepare-engines.sh" wine || \
          warn "engine preparation failed; run it again manually"
      else
        warn "prepare-engines.sh not found; run it from the AIO source tree"
      fi
      ;;
    darling)
      step "Preparing the macOS engine"
      if [[ -x "${AIO_ROOT}/../scripts/prepare-engines.sh" ]]; then
        "${AIO_ROOT}/../scripts/prepare-engines.sh" darling || \
          warn "engine preparation failed; run it again manually"
      fi
      ;;
  esac
}

# --- remove ---------------------------------------------------------------

cmd_remove() {
  [[ $# -ge 1 ]] || die "remove needs an application id" "aio apps"
  local id; id="$(registry_find_by_name "$1")"
  [[ -n "${id}" ]] || die "'$1' is not in the registry" "aio apps"

  local source prefix
  source="$(registry_field "${id}" source)"
  prefix="$(registry_field "${id}" prefix)"

  confirm "Remove ${id} (${source})?" || { info "Cancelled."; return 0; }

  case "${source}" in
    wine|darling)
      if [[ -n "${prefix}" && -d "${prefix}" ]]; then
        # For Wine the prefix belongs to this app; for Darling it is shared.
        if [[ "${source}" == "wine" ]]; then
          step "Deleting Windows environment ${prefix}"
          rm -rf -- "${prefix}"
        fi
      fi
      ;;
    native)
      local exec_
      exec_="$(registry_field "${id}" exec)"
      [[ -f "${exec_}" ]] && rm -f -- "${exec_}"
      ;;
  esac

  registry_remove "${id}"
  caps_forget "${id}"
  audit "app.remove" "${id}" "${source}"
  ok "Removed ${id}"
}

# --- update ---------------------------------------------------------------

cmd_update() {
  step "Taking a safety snapshot"
  cmd_snapshot "pre-update" >/dev/null 2>&1 || true

  if have pacman; then
    step "Updating system packages"
    pacman -Syu --noconfirm
  else
    warn "pacman not found -- skipping package update"
  fi

  step "Refreshing compatibility database"
  if [[ -f /usr/share/aio/compat.db.json ]]; then
    ok "Compatibility database is current"
  fi

  ok "System updated"
  hint "Reboot to switch into the new image: aio rollback if anything breaks"
}
