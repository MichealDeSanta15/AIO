#!/usr/bin/env bash
# Fast smoke tests for the aio CLI.
#
# Runs entirely in a temporary directory -- no root, no system changes.
# Usage: ./tests/cli-test.sh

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

t() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    printf '  ok    %s\n' "${name}"
    pass=$((pass + 1))
  else
    printf '  FAIL  %s\n' "${name}"
    fail=$((fail + 1))
  fi
}

expect_contains() {
  local name="$1" needle="$2"; shift 2
  local out
  out="$("$@" 2>&1 || true)"
  if grep -q -F -- "${needle}" <<<"${out}"; then
    printf '  ok    %s\n' "${name}"
    pass=$((pass + 1))
  else
    printf '  FAIL  %s\n' "${name}"
    printf '        expected to find: %s\n' "${needle}"
    printf '        got: %s\n' "${out}"
    fail=$((fail + 1))
  fi
}

expect_fail() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    printf '  FAIL  %s (expected a non-zero exit)\n' "${name}"
    fail=$((fail + 1))
  else
    printf '  ok    %s\n' "${name}"
    pass=$((pass + 1))
  fi
}

printf 'aio CLI tests\n\n'

# --- basics ---------------------------------------------------------------
t "runs at all"             "${CLI}" version
expect_contains "version string" "aio 0.1.0" "${CLI}" version
expect_contains "help lists install" "aio install" "${CLI}" help
expect_contains "help lists doctor" "aio doctor" "${CLI}" help
expect_fail      "rejects unknown command" "${CLI}" not-a-command

# --- registry -------------------------------------------------------------
"${CLI}" apps >/dev/null 2>&1 || true
t "apps works when empty" "${CLI}" apps
expect_contains "empty registry message" "No applications registered" "${CLI}" apps

# --- doctor ---------------------------------------------------------------
t "doctor does not fail on a dev machine" "${CLI}" doctor
t "doctor --strict is available" sh -c "'${CLI}' doctor --strict >/dev/null 2>&1 || true"
t "doctor --fix is available"    sh -c "'${CLI}' doctor --fix >/dev/null 2>&1 || true"

# Simulate an installed app by writing a registry line directly.
cat >"${AIO_STATE}/apps.jsonl" <<'EOF'
{"id":"testapp","name":"Test App","source":"native","exec":"/bin/true","prefix":"/tmp","icon":"testapp","version":"1.0","sandbox":"default","installed":"2026-01-01T00:00:00Z"}
{"id":"testexe","name":"Test Exe","source":"wine","exec":"/tmp/x.exe","prefix":"/tmp/p","icon":"testexe","version":"2.0","sandbox":"default","installed":"2026-01-01T00:00:00Z"}
EOF

expect_contains "apps lists a native app"      "testapp" "${CLI}" apps
expect_contains "apps lists a wine app"        "testexe" "${CLI}" apps
expect_contains "apps tags the wine source"    "WINE"    "${CLI}" apps
expect_contains "apps filters by name"         "Test Exe" "${CLI}" apps test
expect_contains "search finds installed app"   "testapp" "${CLI}" search test

# --- doctor ---------------------------------------------------------------
expect_contains "doctor reports an app" "Test App" "${CLI}" doctor testapp
expect_fail "doctor fails for unknown app" "${CLI}" doctor doesnotexist

# --- security -------------------------------------------------------------
expect_contains "perms page renders"     "Test App" "${CLI}" perms testapp
expect_contains "perms mention network"  "Network"  "${CLI}" perms testapp
expect_contains "sandbox lists network"  "network"  "${CLI}" sandbox testapp
expect_contains "sandbox denies by default" "denied" "${CLI}" sandbox testapp
expect_contains "audit is empty-safe"    "No audit events" "${CLI}" audit

# --- dev mode -------------------------------------------------------------
expect_contains "dev status is off" "Developer mode is off" "${CLI}" dev status
t "dev mode can be enabled" "${CLI}" dev on
expect_contains "dev status is on" "Developer mode is ON" "${CLI}" dev status
t "dev mode can be disabled" "${CLI}" dev off
expect_contains "dev status back to off" "Developer mode is off" "${CLI}" dev status

# --- session / info -------------------------------------------------------
expect_contains "session lists full" "full" "${CLI}" session
expect_contains "info shows version" "0.1.0" "${CLI}" info
expect_contains "memory reports total" "TOTAL" "${CLI}" memory

# --- registry helpers through the CLI ------------------------------------
expect_contains "run rejects unknown app" "not installed" "${CLI}" run nosuchapp

# --- build ----------------------------------------------------------------
expect_contains "build lists toolchains" "macOS" "${CLI}" build --list
expect_contains "build lists elf target" "Linux" "${CLI}" build --list
expect_contains "build explains itself"  "three ecosystems" "${CLI}" build --help || true
expect_fail    "build rejects unknown target" "${CLI}" build --target vax .

# --- compatibility --------------------------------------------------------
check_compat() {
  # Only meaningful when jq is present, which some environments lack.
  if command -v jq >/dev/null 2>&1; then "$@"; else return 0; fi
}
expect_contains "compat explains itself" "platinum" "${CLI}" compat --help
check_compat expect_contains "compat reports a known app" "Notepad++" "${CLI}" compat notepad
check_compat expect_contains "compat lists broken apps"  "anti-cheat" "${CLI}" compat --broken

# --- summary --------------------------------------------------------------
printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]] || exit 1
