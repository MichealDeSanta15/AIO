#!/usr/bin/env bash
# Verify that `aio build` really produces three different binary formats from
# one source tree. Skips gracefully when no cross toolchain is installed.
#
# This is the check that keeps the headline feature honest: it inspects the
# magic bytes of the output rather than trusting the exit code.

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"
CLI="${ROOT}/cli/aio"

TESTDIR="$(mktemp -d)"
trap 'rm -rf -- "${TESTDIR}"' EXIT

export AIO_STATE="${TESTDIR}/state"
export HOME="${TESTDIR}/home"
export NO_COLOR=1
mkdir -p "${AIO_STATE}" "${HOME}"

pass=0
fail=0
ok_() { printf '  ok    %s\n' "$*"; pass=$((pass + 1)); }
no_() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

printf 'aio build tests\n\n'

# --- availability ----------------------------------------------------------
have_any=0
if command -v zig >/dev/null 2>&1; then have_any=1; fi
if command -v gcc >/dev/null 2>&1 || command -v cc >/dev/null 2>&1; then have_any=1; fi
if command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then have_any=1; fi

if [[ "${have_any}" -eq 0 ]]; then
  printf '  skip  no C toolchain installed (zig, gcc or mingw-w64)\n'
  printf '        install one to exercise this test: aio install zig\n'
  printf '\n0 passed, 0 failed (skipped)\n'
  exit 0
fi

# --- source ----------------------------------------------------------------
SRC="${TESTDIR}/hello"
mkdir -p "${SRC}"
cat >"${SRC}/hello.c" <<'EOF'
#include <stdio.h>

int main(void) {
    printf("hello from AIO\n");
    return 0;
}
EOF

# The toolchain table must always render.
LIST_OUT="$("${CLI}" build --list)"
if grep -q -F 'TARGET' <<<"${LIST_OUT}"; then
  ok_ "build --list renders a table"
else
  no_ "build --list renders a table"
fi

# --- build all -------------------------------------------------------------
OUT="${TESTDIR}/out"
if "${CLI}" build --all --out "${OUT}" "${SRC}" >"${TESTDIR}/log" 2>&1; then
  ok_ "build --all completed"
else
  no_ "build --all completed"
  sed 's/^/        /' "${TESTDIR}/log"
fi

# --- verify real formats by magic bytes -----------------------------------
magic_of() { od -An -tx1 -N4 "$1" 2>/dev/null | tr -d ' \n'; }

check_magic() {
  local label="$1" file="$2" expected="$3"
  if [[ ! -f "${file}" ]]; then
    no_ "${label}: file missing"
    return
  fi
  local m
  m="$(magic_of "${file}")"
  if [[ "${m}" == "${expected}"* ]]; then
    ok_ "${label}: ${m}"
  else
    no_ "${label}: expected ${expected}, got ${m}"
  fi
}

# Only assert on targets the machine claims it can build.
if command -v zig >/dev/null 2>&1; then
  check_magic "Linux ELF"   "${OUT}/elf/$(basename "${SRC}")"                       "7f454c46"
  check_magic "Windows PE"  "${OUT}/pe/$(basename "${SRC}").exe"                    "4d5a"
  check_magic "macOS Mach-O" "${OUT}/macho/$(basename "${SRC}")"                    "cffaedfe"
else
  check_magic "Linux ELF" "${OUT}/elf/$(basename "${SRC}")" "7f454c46" || true
fi

# --- error handling --------------------------------------------------------
if "${CLI}" build --target vax "${SRC}" >/dev/null 2>&1; then
  no_ "rejects an unknown target"
else
  ok_ "rejects an unknown target"
fi

printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]] || exit 1
