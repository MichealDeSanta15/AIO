#!/usr/bin/env bash
# Ensure every script is executable in the git index.
#
# Windows filesystems have no executable bit, so committing from Windows silently
# records mode 100644. Linux checkouts then cannot run anything, and CI fails
# with "Permission denied" rather than anything informative. Run this after
# adding a script, or when CI reports a mysterious failure.
#
# Usage: ./scripts/fix-exec-bits.sh [--check]

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

CHECK=0
[[ "${1:-}" == "--check" ]] && CHECK=1

# Files that must be executable.
mapfile -t FILES < <(
  {
    git ls-files
  } | grep -E '(^cli/aio$|\.sh$)'
)

if [[ "${#FILES[@]}" -eq 0 ]]; then
  printf 'no scripts found\n' >&2
  exit 0
fi

missing=0
for f in "${FILES[@]}"; do
  mode="$(git ls-files -s -- "${f}" | awk '{print $1}')"
  if [[ "${mode}" == "100755" ]]; then
    [[ "${CHECK}" -eq 0 ]] && printf '  ok       %s\n' "${f}"
  else
    missing=$((missing + 1))
    if [[ "${CHECK}" -eq 1 ]]; then
      printf '  NOT EXEC %s (index mode %s)\n' "${f}" "${mode:-?}"
    else
      git update-index --chmod=+x -- "${f}"
      printf '  fixed    %s\n' "${f}"
    fi
  fi
done

if [[ "${CHECK}" -eq 1 ]]; then
  if [[ "${missing}" -gt 0 ]]; then
    printf '\n%d file(s) are not executable in the git index.\n' "${missing}" >&2
    printf 'Fix with: ./scripts/fix-exec-bits.sh\n' >&2
    exit 1
  fi
  printf '\nall %d script(s) are executable in the index\n' "${#FILES[@]}"
else
  [[ "${missing}" -gt 0 ]] && printf '\nfixed %d file(s); commit the mode change\n' "${missing}"
fi
