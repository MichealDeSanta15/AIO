#!/usr/bin/env bash
# Check every package name in iso/packages.x86_64 against the Arch repositories
# using the public web API.
#
# This is a convenience for development: it works without a synchronised pacman
# database. It is deliberately NOT part of CI, because it depends on a remote
# service that rate-limits and occasionally fails, and a flaky network must not
# fail a build. In CI, validate-profile.sh performs the authoritative check
# against a real pacman database inside the build container.
#
# A name is only reported as missing when the API answered and said no. A
# request that fails for any other reason is counted separately and does not
# fail the run.

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

LIST="iso/packages.x86_64"
API="https://archlinux.org/packages/search/json/"

have() { command -v -- "$1" >/dev/null 2>&1; }

if ! have curl; then
  printf 'skip: curl is not installed\n'
  exit 0
fi
if ! have jq; then
  printf 'skip: jq is not installed\n'
  exit 0
fi

# Ask once whether the API is usable at all, so an offline run is a clean skip.
if ! curl -fsS --max-time 10 --retry 2 --retry-delay 2 \
     -G --data-urlencode "name=bash" "${API}" 2>/dev/null \
     | jq -e '.results | length > 0' >/dev/null 2>&1; then
  printf 'skip: the Arch package API is unreachable\n'
  exit 0
fi

missing=0
unknown=0
checked=0
printf 'checking package names against the Arch repositories\n\n'

while IFS= read -r pkg; do
  [[ -z "${pkg}" || "${pkg}" == \#* ]] && continue
  checked=$((checked + 1))

  # --data-urlencode matters: a package name may contain '+', which means a
  # space in a query string unless it is encoded.
  if ! body="$(curl -fsS --max-time 15 --retry 2 --retry-delay 2 \
        -G --data-urlencode "name=${pkg}" "${API}" 2>/dev/null)"; then
    printf '  unknown  %s (the API did not answer)\n' "${pkg}" >&2
    unknown=$((unknown + 1))
    continue
  fi

  if ! count="$(printf '%s' "${body}" | jq -r '.results | length' 2>/dev/null)"; then
    printf '  unknown  %s (unreadable response)\n' "${pkg}" >&2
    unknown=$((unknown + 1))
    continue
  fi

  if [[ "${count}" -gt 0 ]]; then
    continue
  fi

  printf '  MISSING  %s\n' "${pkg}" >&2
  missing=$((missing + 1))
done <"${LIST}"

printf '\n'
if [[ "${unknown}" -gt 0 ]]; then
  printf 'warning: %d of %d checks could not be completed\n' "${unknown}" "${checked}" >&2
fi

if [[ "${missing}" -eq 0 ]]; then
  printf 'all %d confirmed package names resolve\n' "$((checked - unknown))"
  exit 0
fi

printf '%d of %d package names do not exist in the official repositories\n' \
  "${missing}" "${checked}" >&2
printf 'Arch only. Names in the AUR must be built and shipped via the AIO\n' >&2
printf 'repository; see packaging/generate.sh.\n' >&2
exit 1