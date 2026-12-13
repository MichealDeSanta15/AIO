#!/usr/bin/env bash
# Registry tests.
#
# The registry is the single source of truth for what is installed, and it is
# written and read by two different code paths (jq, and a sed fallback for
# machines without jq). If those disagree, applications vanish or resolve to the
# wrong thing. This suite proves they agree, including for awkward values.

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
export AIO_ASSUME_YES=1
mkdir -p "${AIO_STATE}" "${HOME}"

pass=0
fail=0
ok_() { printf '  ok    %s\n' "$*"; pass=$((pass + 1)); }
no_() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

expect() {
  local name="$1" want="$2" got="$3"
  if [[ "${got}" == "${want}" ]]; then ok_ "${name}"
  else no_ "${name}"; printf '        want: %s\n        got:  %s\n' "${want}" "${got}"; fi
}

printf 'aio registry tests\n\n'

# --- awkward values --------------------------------------------------------
# A Windows path with backslashes, a name with spaces and punctuation, and a
# prefix containing a colon. All of these occur in practice.
ID="my-app"
NAME="My App (Beta) 2.0"
PREFIX="/home/someone/.aio/wine/my-app"

printf '%s\n' \
  "{\"id\":\"${ID}\",\"name\":\"${NAME}\",\"source\":\"wine\",\"exec\":\"C:\\\\Program Files\\\\My App\\\\app.exe\",\"prefix\":\"${PREFIX}\",\"icon\":\"my-app\",\"version\":\"2.0\",\"sandbox\":\"default\",\"installed\":\"2026-01-01T00:00:00Z\"}" \
  >"${AIO_STATE}/apps.jsonl"

# --- lookups ---------------------------------------------------------------
expect "exact id resolves"        "${ID}" "$("${CLI}" apps 2>/dev/null | awk '/^my-app/ {print $1}')"
expect "name is preserved"        "1" "$("${CLI}" apps 2>/dev/null | grep -c 'My App' || true)"

for query in "my-app" "myapp" "My App" "my app" "MyApp"; do
  if "${CLI}" doctor "${query}" >/dev/null 2>&1; then
    ok_ "resolves by '${query}'"
  else
    no_ "resolves by '${query}'"
  fi
done

# A miss must be a clean miss, not an error that kills the command.
if "${CLI}" doctor "definitely-not-installed" >/dev/null 2>&1; then
  no_ "unknown name is rejected"
else
  ok_ "unknown name is rejected"
fi

# --- the two parsers must agree -------------------------------------------
# AIO_NO_JQ forces the fallback path. Stripping jq from PATH is not a reliable
# way to do this, because on most distributions jq shares /usr/bin with sed,
# grep and awk.
REAL_JQ=""
if command -v jq >/dev/null 2>&1; then REAL_JQ="$(command -v jq)"; fi

if [[ -n "${REAL_JQ}" ]]; then
  a="$("${CLI}" doctor "${ID}" 2>/dev/null)"
  b="$(AIO_NO_JQ=1 "${CLI}" doctor "${ID}" 2>/dev/null)"
  if [[ -n "${a}" && "${a}" == "${b}" ]]; then
    ok_ "jq and fallback parsers agree"
  else
    no_ "jq and fallback parsers agree"
    printf '        with jq: %s\n' "${a}"
    printf '        without: %s\n' "${b}"
  fi

  # And the fallback must resolve the same awkward values on its own.
  for query in "my-app" "myapp" "My App"; do
    if AIO_NO_JQ=1 "${CLI}" doctor "${query}" >/dev/null 2>&1; then
      ok_ "fallback parser resolves '${query}'"
    else
      no_ "fallback parser resolves '${query}'"
    fi
  done
else
  printf '  skip  jq not installed, cannot compare parsers\n'
fi

# --- update semantics ------------------------------------------------------
# Registering the same id twice must replace the entry, not duplicate it.
# `aio sandbox --on` rewrites the registry entry through registry_add.
"${CLI}" sandbox "${ID}" --on >/dev/null 2>&1 || true
"${CLI}" sandbox "${ID}" --on >/dev/null 2>&1 || true
expect "re-registering an id replaces it" "1" \
  "$(grep -c "\"id\":\"${ID}\"" "${AIO_STATE}/apps.jsonl" 2>/dev/null || true)"

# --- removal ---------------------------------------------------------------
"${CLI}" remove "${ID}" >/dev/null 2>&1 || true
expect "removal empties the registry" "0" \
  "$(grep -c "\"id\":\"${ID}\"" "${AIO_STATE}/apps.jsonl" 2>/dev/null || true)"

# --- empty registry --------------------------------------------------------
if "${CLI}" apps >/dev/null 2>&1; then ok_ "empty registry is not an error"
else no_ "empty registry is not an error"; fi

# --- corrupt line ----------------------------------------------------------
# A truncated line must not crash every command.
printf '%s\n' '{"id":"broken","name":' >>"${AIO_STATE}/apps.jsonl"
if "${CLI}" apps >/dev/null 2>&1; then ok_ "a corrupt line does not crash listings"
else no_ "a corrupt line does not crash listings"; fi

printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]] || exit 1