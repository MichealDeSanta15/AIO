#!/usr/bin/env bash
# Check every package name in iso/packages.x86_64 against the Arch repositories
# using the public web API.
#
# This exists because the build fails only at the very end when a name is wrong,
# and because validate-profile.sh needs a synchronised pacman database, which
# not every machine has. This needs curl and jq, and skips cleanly without them.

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

# Establish whether the API is reachable at all, so an offline run is a skip
# rather than a wall of false failures.
if ! curl -fsS --max-time 10 -G --data-urlencode "name=bash" "${API}" 2>/dev/null \
     | jq -e '.results | length > 0' >/dev/null 2>&1; then
  printf 'skip: the Arch package API is unreachable\n'
  exit 0
fi

missing=0
checked=0
printf 'checking package names against the Arch repositories\n\n'

while IFS= read -r pkg; do
  [[ -z "${pkg}" || "${pkg}" == \#* ]] && continue
  checked=$((checked + 1))
  # --data-urlencode is required: a package name may contain '+', which means
  # a space in a query string unless it is encoded.
  if curl -fsS --max-time 10 -G --data-urlencode "name=${pkg}" "${API}" 2>/dev/null \
       | jq -e '.results | length > 0' >/dev/null 2>&1; then
    continue
  fi
  printf '  MISSING  %s\n' "${pkg}" >&2
  missing=$((missing + 1))
done <"${LIST}"

printf '\n'
if [[ "${missing}" -eq 0 ]]; then
  printf 'all %d package names resolve\n' "${checked}"
  exit 0
fi

printf '%d of %d package names do not exist in the official repositories\n' \
  "${missing}" "${checked}" >&2
printf 'Note: Arch only. Names in the AUR must be built and shipped via the AIO\n' >&2
printf 'repository; see packaging/generate.sh.\n' >&2
exit 1