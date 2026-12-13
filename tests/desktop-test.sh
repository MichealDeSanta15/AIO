#!/usr/bin/env bash
# Validate the desktop integration files.
#
# A malformed .desktop or MIME file is silently ignored by the desktop, so the
# failure mode is "double-click does nothing" with no error anywhere. These
# checks catch that.

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

pass=0
fail=0
ok_() { printf '  ok    %s\n' "$*"; pass=$((pass + 1)); }
no_() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

printf 'desktop integration tests\n\n'

DESKTOP="configs/applications/aio-install.desktop"
MIME="configs/mime/aio.xml"

# --- desktop file ----------------------------------------------------------
if [[ -f "${DESKTOP}" ]]; then ok_ "desktop file exists"; else no_ "desktop file exists"; fi

if grep -qx '\[Desktop Entry\]' "${DESKTOP}"; then
  ok_ "has a [Desktop Entry] group"
else
  no_ "has a [Desktop Entry] group"
fi

for key in Type Name Exec Icon; do
  if grep -q "^${key}=" "${DESKTOP}"; then ok_ "declares ${key}"
  else no_ "declares ${key}"; fi
done

if grep -qx 'Type=Application' "${DESKTOP}"; then ok_ "is an Application type"
else no_ "is an Application type"; fi

if grep -q '^Exec=aio install %f' "${DESKTOP}"; then ok_ "passes the file to aio"
else no_ "passes the file to aio"; fi

# Every MIME type the action claims must be declared somewhere we control.
while IFS= read -r mime; do
  [[ -n "${mime}" ]] || continue
  case "${mime}" in
    application/x-ms-dos-executable)   ok_ "uses a standard MIME type: ${mime}" ;;
    *)
      if grep -q "mime-type type=\"${mime}\"" "${MIME}"; then
        ok_ "declares ${mime} in aio.xml"
      else
        no_ "declares ${mime} in aio.xml"
      fi
      ;;
  esac
done < <(sed -n 's/^MimeType=//p' "${DESKTOP}" | tr ';' '\n')

# --- MIME file -------------------------------------------------------------
if [[ -f "${MIME}" ]]; then ok_ "MIME file exists"; else no_ "MIME file exists"; fi

# Well-formed XML, if a parser is available. A script file avoids the quoting
# hazards of passing Python inline.
# A working python3, not the Microsoft Store stub that always fails.
usable_python3() {
  command -v python3 >/dev/null 2>&1 || return 1
  local ver
  ver="$(python3 -c 'import sys; print(sys.version_info[0])' 2>/dev/null || true)"
  [[ "${ver}" == "3" ]]
}

xml_ok() {
  local file="$1"
  if command -v xmllint >/dev/null 2>&1; then
    xmllint --noout "${file}" >/dev/null 2>&1
    return $?
  fi
  if usable_python3; then
    python3 -c '
import sys
import xml.etree.ElementTree as ET
try:
    ET.parse(sys.argv[1])
except Exception as exc:
    print(exc, file=sys.stderr)
    sys.exit(1)
' "${file}" >/dev/null 2>&1
    return $?
  fi
  return 0
}

if command -v xmllint >/dev/null 2>&1 || usable_python3; then
  if xml_ok "${MIME}"; then ok_ "MIME file is well-formed XML"
  else no_ "MIME file is well-formed XML"; fi
else
  printf '  skip  no XML parser available\n'
fi

# A .dmg is a UDIF image: the magic at offset 0 is "koly" (the trailer marker is
# at the end, the header magic is at the start for the koly trailer layout).
if grep -q 'value="koly"' "${MIME}"; then ok_ "detects .dmg by magic"
else no_ "detects .dmg by magic"; fi

if grep -q 'value="xar!"' "${MIME}"; then ok_ "detects .pkg (xar) by magic"
else no_ "detects .pkg (xar) by magic"; fi

for glob in '*.dmg' '*.pkg' '*.AppImage'; do
  if grep -q -F "pattern=\"${glob}\"" "${MIME}"; then ok_ "declares ${glob}"
  else no_ "declares ${glob}"; fi
done

# --- staging ---------------------------------------------------------------
if grep -q 'aio-install.desktop' scripts/stage-profile.sh; then
  ok_ "staging includes the desktop action"
else
  no_ "staging includes the desktop action"
fi

printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]] || exit 1