#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- engine adapters.
#
# An "engine" executes one ecosystem's binaries:
#   native  -- the kernel, via execve
#   wine    -- Wine for PE binaries
#   darling -- Darling for Mach-O binaries
#
# Adapters are deliberately thin. They detect, prepare, launch. They never
# reimplement the engine's own logic, because upstream owns that.

# --- detection ------------------------------------------------------------

engine_for_file() {
  local path="$1"
  if is_app_bundle "${path}"; then printf 'darling'; return; fi
  case "$(ext_of "${path}")" in
    exe|msi|dll|bat|cmd) printf 'wine' ;;
    dmg|pkg)             printf 'darling' ;;
    appimage)            printf 'native' ;;
    elf|bin|run|'' )     printf 'native' ;;
    *)                   printf 'native' ;;
  esac
}

engine_available() {
  case "$1" in
    wine)    have wine && have wineboot ;;
    darling) have darling ;;
    native)  return 0 ;;
    *)       return 1 ;;
  esac
}

engine_hint() {
  case "$1" in
    wine)    printf 'aio install wine' ;;
    darling) printf 'aio install darling' ;;
    *)       printf 'aio doctor' ;;
  esac
}

# --- macOS bundle metadata ------------------------------------------------

# plist_value <Info.plist> <key>
# Tries every available parser and only falls through when one yields nothing.
# A present-but-broken python3 must not defeat the XML fallback.
plist_value() {
  local plist="$1" key="$2"
  [[ -f "${plist}" ]] || return 0

  local out=''

  # 1. Native parser, when the host provides one.
  if have plutil; then
    out="$(plutil -extract "${key}" raw -o - "${plist}" 2>/dev/null || true)"
    [[ -n "${out}" ]] && { printf '%s' "${out}"; return 0; }
  fi

  # 2. Python, handling both XML and binary plists.
  if usable_python3; then
    out="$(python3 - "${plist}" "${key}" <<'PY' 2>/dev/null || true
import plistlib, sys
try:
    with open(sys.argv[1], 'rb') as fh:
        data = plistlib.load(fh)
except Exception:
    sys.exit(0)
value = data.get(sys.argv[2])
if isinstance(value, bool):
    print('true' if value else 'false')
elif isinstance(value, (str, int, float)):
    print(value)
PY
)"
    [[ -n "${out}" ]] && { printf '%s' "${out}"; return 0; }
  fi

  # 3. XML fallback. Keys and values are usually adjacent on one line.
  out="$(sed -n "s:.*<key>${key}</key>[[:space:]]*<string>\(.*\)</string>.*:\1:p" \
    "${plist}" || true)"
  out="${out%%$'\n'*}"
  [[ -n "${out}" ]] && { printf '%s' "${out}"; return 0; }

  # 4. XML fallback where the value sits on the following line.
  out="$(awk -v k="${key}" '
    index($0, "<key>" k "</key>") { found = 1; next }
    found && /<string>/ {
      line = $0
      sub(/^.*<string>/, "", line)
      sub(/<\/string>.*$/, "", line)
      print line
      exit
    }
    found && /<[^s]/ { exit }
  ' "${plist}")"
  [[ -n "${out}" ]] && printf '%s' "${out}"
  return 0
}

bundle_executable() {
  local bundle="$1" plist="${1}/Contents/Info.plist"
  local exe
  exe="$(plist_value "${plist}" CFBundleExecutable)"
  if [[ -n "${exe}" && -x "${bundle}/Contents/MacOS/${exe}" ]]; then
    printf '%s' "${bundle}/Contents/MacOS/${exe}"
    return 0
  fi
  # Fall back to the first executable in Contents/MacOS.
  find "${bundle}/Contents/MacOS" -maxdepth 1 -type f -perm -u+x 2>/dev/null \
    | head -n 1 || true
  return 0
}

bundle_identifier() {
  local plist="${1}/Contents/Info.plist"
  local id
  id="$(plist_value "${plist}" CFBundleIdentifier)"
  [[ -n "${id}" ]] || id="local.$(slug "${1##*/}")"
  printf '%s' "${id}"
}

bundle_name() {
  local plist="${1}/Contents/Info.plist"
  local name
  name="$(plist_value "${plist}" CFBundleName)"
  [[ -n "${name}" ]] || name="$(basename "${1}" .app)"
  printf '%s' "${name}"
}

# --- macOS install helpers ------------------------------------------------

darling_prefix() { printf '%s/prefix' "${AIO_DARLING_ROOT}"; }

darling_available() { have darling || [[ -x "${AIO_DARLING_ROOT}/bin/darling" ]]; }

# Install an .app bundle into the Darling prefix.
install_app_bundle() {
  local bundle="$1" id name prefix dest executable
  prefix="$(darling_prefix)"
  name="$(bundle_name "${bundle}")"
  # Users type the id, so derive it from the friendly name, not the reverse-DNS
  # bundle identifier. The real identifier stays discoverable from Info.plist.
  id="$(slug "${name}")"
  [[ -n "${id}" ]] || id="$(slug "$(bundle_identifier "${bundle}")")"
  dest="${prefix}/Applications/$(basename "${bundle}")"

  compat_predict "${name}" darling

  step "Installing macOS application: ${name}"
  mkdir -p "${prefix}/Applications"

  if [[ -d "${dest}" ]]; then
    warn "Replacing existing ${dest}"
    rm -rf -- "${dest}"
  fi
  cp -a -- "${bundle}" "${dest}"

  executable="$(bundle_executable "${dest}")"
  [[ -n "${executable}" ]] || die "no executable found inside ${bundle}" \
    "this bundle looks malformed"

  registry_add "${id}" \
    "${name}" darling "${executable}" "${dest}" "${id}" "${AIO_VERSION}" default
  audit "app.install" "${id}" "darling bundle=${dest}"
  ok "Installed ${name} (${id})"
  hint "Launch it with: aio run ${id}"
}

# Mount a .dmg read-only and hand back the mount point.
# Requires either Darling's hdiutil, or dmg2img + a mount loop.
dmg_mount() {
  local dmg="$1" mnt="$2"
  mkdir -p "${mnt}"

  if have hdiutil; then
    hdiutil attach -readonly -nobrowse -mountpoint "${mnt}" "${dmg}" >/dev/null
    return $?
  fi

  if have dmg2img; then
    local img="${mnt}.img"
    dmg2img -i "${dmg}" -o "${img}" >/dev/null 2>&1 \
      || die "dmg2img failed on ${dmg}" "the image may be encrypted"
    if have 7z; then
      # Portable fallback: extract without mounting.
      7z x -y -o"${mnt}" "${img}" >/dev/null 2>&1 || true
      rm -f -- "${img}"
      return 0
    fi
    mount -o loop,ro "${img}" "${mnt}" 2>/dev/null \
      || die "cannot mount converted image" "try installing pkgutils"
    return 0
  fi

  die "no tool available to read .dmg" "aio install darling  (or dmg2img)"
}

dmg_unmount() {
  local mnt="$1"
  have hdiutil && hdiutil detach "${mnt}" >/dev/null 2>&1 || true
  umount "${mnt}" 2>/dev/null || true
}

# --- Wine install helpers -------------------------------------------------

wine_prefix() { printf '%s/%s' "${AIO_WINE_ROOT}" "$1"; }

wine_available() { have wine && have wineboot; }

# Create a baseline per-app prefix using a btrfs reflink when possible.
wine_prefix_create() {
  local id="$1" prefix
  prefix="$(wine_prefix "${id}")"
  [[ -d "${prefix}" ]] && { printf '%s' "${prefix}"; return 0; }

  mkdir -p "${prefix}"
  step "Creating isolated Windows environment for ${id}"

  local baseline="${AIO_WINE_ROOT}/.baseline"
  if [[ -d "${baseline}" ]] && have cp; then
    # Reflink if the filesystem supports it, else copy.
    cp -a --reflink=auto "${baseline}/." "${prefix}/" 2>/dev/null || true
  fi

  WINEARCH=win64 WINEPREFIX="${prefix}" WINEDEBUG=-all \
    wineboot --init >/dev/null 2>&1 || true

  printf '%s' "${prefix}"
}

wine_install_dlls() {
  local prefix="$1"
  local dxvk="${AIO_WINE_ROOT}/.runtime/dxvk"
  [[ -d "${dxvk}" ]] || return 0
  step "Applying Direct3D translation layer"
  cp -a -- "${dxvk}/x64/." "${prefix}/drive_c/windows/system32/" 2>/dev/null || true
  cp -a -- "${dxvk}/x32/." "${prefix}/drive_c/windows/syswow64/" 2>/dev/null || true
}

# Find launchable executables created by an installer.
wine_find_targets() {
  local prefix="$1"
  find "${prefix}/drive_c" \
    \( -path '*/windows/*' -o -path '*/ProgramData/*' \) -prune -o \
    -type f -iname '*.exe' -print 2>/dev/null | head -n 25
}

# --- native ---------------------------------------------------------------

install_appimage() {
  local file="$1" id name dest
  id="$(slug "$(basename "${file}" .AppImage)")"
  name="$(basename "${file}" .AppImage)"
  dest="${HOME}/.local/bin/${id}"

  step "Installing AppImage: ${name}"
  mkdir -p "$(dirname "${dest}")"
  cp -a -- "${file}" "${dest}"
  chmod +x "${dest}"

  registry_add "${id}" "${name}" native "${dest}" "$(dirname "${dest}")" \
    "${id}" "${AIO_VERSION}" default
  audit "app.install" "${id}" "appimage ${dest}"
  ok "Installed ${name} (${id})"
}

install_native_binary() {
  local file="$1" id name dest
  id="$(slug "$(basename "${file}")")"
  name="$(basename "${file}")"
  dest="${HOME}/.local/bin/${id}"

  step "Installing binary: ${name}"
  mkdir -p "$(dirname "${dest}")"
  cp -a -- "${file}" "${dest}"
  chmod +x "${dest}"

  registry_add "${id}" "${name}" native "${dest}" "$(dirname "${dest}")" \
    "${id}" "${AIO_VERSION}" default
  audit "app.install" "${id}" "binary ${dest}"
  ok "Installed ${name} (${id})"
}
