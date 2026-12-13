#!/usr/bin/env bash
# Install desktop integration: MIME types and the "Install with AIO" action.
#
# Without this, double-clicking a .exe does nothing or opens an archive tool.
# Run on a real system, not during the ISO build (which stages the files).

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"

say()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

have() { command -v -- "$1" >/dev/null 2>&1; }

say "installing MIME types"
install -Dm644 "${ROOT}/configs/mime/aio.xml" \
  /usr/share/mime/packages/aio.xml

say "installing the desktop action"
install -Dm644 "${ROOT}/configs/applications/aio-install.desktop" \
  /usr/share/applications/aio-install.desktop

say "refreshing caches"
if have update-mime-database; then
  update-mime-database /usr/share/mime
else
  warn "update-mime-database not found; MIME types will apply after the next login"
fi

if have update-desktop-database; then
  update-desktop-database /usr/share/applications 2>/dev/null || true
else
  warn "update-desktop-database not found"
fi

say "setting AIO as the default handler"
for mime in \
  application/x-ms-dos-executable \
  application/x-msi \
  application/x-apple-diskimage \
  application/x-apple-pkg \
  application/x-iso9660-appimage
do
  if have xdg-mime; then
    xdg-mime default aio-install.desktop "${mime}" 2>/dev/null || true
  fi
done

if have xdg-mime; then
  say "current associations"
  for mime in application/x-ms-dos-executable application/x-apple-diskimage; do
    printf '  %-34s %s\n' "${mime}" "$(xdg-mime query default "${mime}" 2>/dev/null || printf 'unset')"
  done
fi

say "done"