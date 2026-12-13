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

say "boot loaders"
# The profile declares bootmodes; each one needs its directory and its package.
if grep -q "bios.syslinux" "${PROFILE}/profiledef.sh"; then
  if [[ -d "${PROFILE}/syslinux" ]]; then ok "syslinux/"; else bad "missing syslinux/ (required by bootmodes)"; fi
  if [[ -f "${PROFILE}/syslinux/syslinux.cfg" ]]; then ok "syslinux.cfg"; else bad "missing syslinux/syslinux.cfg"; fi
  if grep -qx 'syslinux' "${PROFILE}/packages.x86_64"; then
    ok "syslinux package listed"
  else
    bad "syslinux must be in packages.x86_64"
  fi
fi
if grep -q "uefi.systemd-boot" "${PROFILE}/profiledef.sh"; then
  if [[ -d "${PROFILE}/efiboot" ]]; then ok "efiboot/"; else bad "missing efiboot/"; fi
  if grep -qx 'systemd' "${PROFILE}/packages.x86_64"; then
    ok "systemd package listed"
  else
    bad "systemd must be in packages.x86_64"
  fi
fi

# Deprecated boot mode names produce a warning today and an error eventually.
if grep -qE "(bios\.syslinux\.(mbr|eltorito)|uefi-x64\.systemd-boot)" "${PROFILE}/profiledef.sh"; then
  bad "profiledef.sh uses deprecated boot mode names"
else
  ok "boot mode names are current"
fi

say "shell scripts are runnable"
while IFS= read -r s; do
  if [[ -x "${s}" ]]; then ok "$(realpath --relative-to="${ROOT}" "${s}")"
  else bad "not executable: ${s}"; fi
  bash -n "${s}" 2>/dev/null || bad "syntax error: ${s}"
done < <(find "${PROFILE}" -name '*.sh')

say "package names"
# A full validation needs a working pacman database. Distinguish "database not
# reachable" (environment problem, warn) from "this name is wrong" (real error).
if command -v pacman >/dev/null 2>&1; then
  if ! pacman -Si bash >/dev/null 2>&1; then
    printf '  skip  package database not synchronised; cannot validate names\n'
    printf '        run: pacman -Sy\n'
  else
    multilib=0
    pacman -Si wine >/dev/null 2>&1 && multilib=1

    unknown=0
    while IFS= read -r pkg; do
      [[ -z "${pkg}" || "${pkg}" == \#* ]] && continue
      if pacman -Si "${pkg}" >/dev/null 2>&1 || pacman -Qi "${pkg}" >/dev/null 2>&1; then
        continue
      fi
      if [[ "${multilib}" -eq 0 ]]; then
        bad "unknown package: ${pkg} (multilib may be disabled in /etc/pacman.conf)"
      else
        bad "unknown package: ${pkg}"
      fi
      unknown=$((unknown + 1))
    done <"${PROFILE}/packages.x86_64"

    [[ "${unknown}" -eq 0 ]] && ok "all package names resolve"
    [[ "${multilib}" -eq 0 ]] && printf '  warn  multilib is not enabled on this host\n'
  fi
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
