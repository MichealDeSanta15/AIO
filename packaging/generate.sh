#!/usr/bin/env bash
# Generate the AIO package repository and refresh PKGBUILD checksums.
#
# Usage:
#   packaging/generate.sh checksums     update sha256sums from the latest tag
#   packaging/generate.sh repo          build the [aio] repository database
#   packaging/generate.sh release       build a tarball for the current tree

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"
OUT="${ROOT}/out/packages"

say()  { printf '==> %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

ACTION="${1:-}"

case "${ACTION}" in
  checksums)
    VERSION="$(git -C "${ROOT}" describe --tags --abbrev=0 2>/dev/null || printf '0.1.0')"
    VERSION="${VERSION#v}"
    say "updating checksums for version ${VERSION}"
    URL="https://github.com/MichealDeSanta15/AIO/archive/refs/tags/v${VERSION}.tar.gz"
    TMP="$(mktemp -d)"
    trap 'rm -rf -- "${TMP}"' EXIT
    if curl -fsSL -o "${TMP}/src.tar.gz" "${URL}"; then
      SUM="$(sha256sum "${TMP}/src.tar.gz" | cut -d' ' -f1)"
      say "sha256 ${SUM}"
      sed -i "s|^sha256sums=.*|sha256sums=('${SUM}')|" \
        "${ROOT}"/packaging/*/PKGBUILD
      say "PKGBUILDs updated"
    else
      die "cannot download ${URL} -- has the tag been pushed?"
    fi
    ;;

  repo)
    command -v repo-add >/dev/null 2>&1 \
      || die "repo-add not found (pacman-contrib)"
    mkdir -p "${OUT}/repo/x86_64"
    say "building packages into ${OUT}/repo/x86_64"
    for pkgbuild in "${ROOT}"/packaging/*/PKGBUILD; do
      dir="$(dirname "${pkgbuild}")"
      ( cd "${dir}" && makepkg -sf --noconfirm )
      cp -v "${dir}"/*.pkg.tar.zst "${OUT}/repo/x86_64/" 2>/dev/null || true
    done
    repo-add "${OUT}/repo/x86_64/aio.db.tar.gz" \
      "${OUT}"/repo/x86_64/*.pkg.tar.zst
    say "repository database written"
    ;;

  release)
    VERSION="${2:-$(git -C "${ROOT}" describe --tags --dirty 2>/dev/null || printf '0.1.0')}"
    NAME="aio-src-${VERSION}"
    mkdir -p "${OUT}"
    say "creating ${OUT}/${NAME}.tar.gz"
    git -C "${ROOT}" archive --format=tar.gz \
      --prefix="${NAME}/" -o "${OUT}/${NAME}.tar.gz" HEAD
    ( cd "${OUT}" && sha256sum "${NAME}.tar.gz" >"${NAME}.tar.gz.sha256" )
    say "wrote ${NAME}.tar.gz and its checksum"
    ;;

  '')
    sed -n '2,14p' "$0"
    ;;

  *)
    die "unknown action '${ACTION}': use checksums, repo or release"
    ;;
esac
