#!/usr/bin/env bash
# Run everything CI runs, locally. One command, no surprises.

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
# ROOT is exported for child scripts that need the tree location.
export ROOT="$PWD"

pass=0
fail=0

section() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
ok_()     { printf '  \033[32mok\033[0m    %s\n' "$*"; pass=$((pass + 1)); }
no_()     { printf '  \033[31mFAIL\033[0m  %s\n' "$*"; fail=$((fail + 1)); }

section "syntax"
while IFS= read -r f; do
  if bash -n "${f}" 2>/dev/null; then
    ok_ "syntax ${f}"
  else
    no_ "syntax ${f}"
    bash -n "${f}" || true
  fi
done < <(printf '%s\n' cli/aio cli/lib/*.sh scripts/*.sh tests/*.sh \
  iso/airootfs/root/customize_airootfs.sh)

section "executable bits (git index)"
if ./scripts/fix-exec-bits.sh --check; then
  ok_ "all scripts executable in the index"
else
  no_ "some scripts are not executable in the index"
fi

section "portability hazards"
if ./scripts/lint-hazards.sh; then
  ok_ "no hazards"
else
  no_ "portability hazards found"
fi

section "shellcheck"
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck -x cli/aio cli/lib/*.sh scripts/*.sh tests/*.sh; then
    ok_ "shellcheck clean"
  else
    no_ "shellcheck reported issues"
  fi
else
  printf '  \033[33mskip\033[0m  shellcheck not installed\n'
fi

section "docs links"
missing=0
while IFS= read -r ref; do
  [[ -f "${ref}" ]] || { no_ "missing doc ${ref}"; missing=1; }
done < <(grep -rhoE '\((docs|plan|cli)/[^)]+\)' README.md docs/ plan/ 2>/dev/null \
         | tr -d '()' | sort -u)
[[ "${missing}" -eq 0 ]] && ok_ "all referenced files exist"

section "iso profile"
if ./scripts/validate-profile.sh >/dev/null 2>&1; then
  ok_ "iso profile valid"
else
  no_ "iso profile invalid"
  ./scripts/validate-profile.sh || true
fi

section "package names (advisory)"
# Remote API: never fatal. The authoritative check runs inside the build
# container against a real pacman database.
if ./scripts/check-package-names.sh; then
  ok_ "package names"
else
  warn "package name check reported problems (see above)"
fi

section "CLI unit tests"
if ./tests/cli-test.sh; then ok_ "cli-test"; else no_ "cli-test"; fi

section "integration tests"
if ./tests/integration-test.sh; then ok_ "integration-test"; else no_ "integration-test"; fi

section "sandbox enforcement"
if ./tests/sandbox-test.sh; then ok_ "sandbox-test"; else no_ "sandbox-test"; fi

section "registry"
if ./tests/registry-test.sh; then ok_ "registry-test"; else no_ "registry-test"; fi

section "desktop integration"
if ./tests/desktop-test.sh >/dev/null 2>&1; then
  ok_ "desktop-test"
else
  no_ "desktop-test"
  ./tests/desktop-test.sh || true
fi

section "build tests"
if ./tests/build-test.sh; then ok_ "build-test"; else no_ "build-test"; fi

printf '\n\033[1m%d checks passed, %d failed\033[0m\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]] || exit 1
