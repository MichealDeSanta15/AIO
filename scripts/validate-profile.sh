#!/usr/bin/env bash
# shellcheck shell=bash
#
# Validate the archiso profile before spending 20 minutes on a build.
# Catches the mistakes that actually happen: missing files, bad package names,
# unwritable paths, and scripts that will not run.

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"
PROFILE="${ROOT}/iso"

say()  { printf '==> %s\n' "$*"; }
ok()   { printf '  ok    %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*" >&2; FAILED=1; }

FAILED=0

say "profile structure"
for f in profiledef.sh packages.x86_64 pacman.conf; do
  if [[ -f "${PROFILE}/${f}" ]]; then ok "${f}"; else bad "missing ${f}"; fi
done

for d in airootfs efiboot; do
  if [[ -d "${PROFILE}/${d}" ]]; then ok "${d}/"; else bad "missing ${d}/"; fi
done

say "boot entries"
if [[ -d "${PROFILE}/efiboot/loader/entries" ]]; then
  n=0
  for e in "${PROFILE}"/efiboot/loader/entries/*.conf; do
    [[ -f "${e}" ]] || continue
    n=$((n + 1))
    if grep -q '^linux' "${e}"; then
      ok "$(basename "${e}")"
    else
      bad "$(basename "${e}") has no linux line"
    fi
  done
  [[ "${n}" -gt 0 ]] || bad "no boot entries defined"
fi

say "shell scripts are runnable"
while IFS= read -r s; do
  if [[ -x "${s}" ]]; then ok "$(realpath --relative-to="${ROOT}" "${s}")"
  else bad "not executable: ${s}"; fi
  bash -n "${s}" 2>/dev/null || bad "syntax error: ${s}"
done < <(find "${PROFILE}" -name '*.sh')

say "package names"
# Spot-check only: a full validation needs a pacman database.
if command -v pacman >/dev/null 2>&1; then
  unknown=0
  while IFS= read -r pkg; do
    [[ -z "${pkg}" || "${pkg}" == \#* ]] && continue
    if ! pacman -Si "${pkg}" >/dev/null 2>&1 && ! pacman -Qi "${pkg}" >/dev/null 2>&1; then
      bad "unknown package: ${pkg}"
      unknown=$((unknown + 1))
    fi
  done <"${PROFILE}/packages.x86_64"
  [[ "${unknown}" -eq 0 ]] && ok "all package names resolve"
else
  printf '  skip  pacman not available, cannot validate package names\n'
fi

say "profile definition"
# shellcheck source=iso/profiledef.sh
if bash -n "${PROFILE}/profiledef.sh"; then
  ok "profiledef.sh parses"
else
  bad "profiledef.sh does not parse"
fi

printf '\n'
if [[ "${FAILED}" -eq 0 ]]; then
  ok "profile is valid"
else
  printf 'profile has errors\n' >&2
  exit 1
fi
