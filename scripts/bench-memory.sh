#!/usr/bin/env bash
# Measure idle and loaded memory, emit JSON, fail on regression.
#
# Run inside the target system (VM or bare metal), not on the host.
# Usage: ./scripts/bench-memory.sh [--json out.json] [--target-mb 1024]

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

JSON_OUT=""
TARGET_MB=1024
SESSION="full"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)     JSON_OUT="$2"; shift 2 ;;
    --target-mb) TARGET_MB="$2"; shift 2 ;;
    --session)  SESSION="$2"; shift 2 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
done

say()  { printf '==> %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

read -r total avail < <(awk '
  /^MemTotal:/     { t=$2 }
  /^MemAvailable:/ { a=$2 }
  END              { printf "%d %d\n", t, a }' /proc/meminfo)

used_mb=$(( (total - avail) / 1024 ))
total_mb=$(( total / 1024 ))

say "session ${SESSION}"
say "total memory ${total_mb} MB"
say "used at idle ${used_mb} MB"

zram_mb=0
  if command -v zramctl >/dev/null 2>&1; then
    zram_mb="$(zramctl --noheadings --output DATA 2>/dev/null \
      | awk 'NR==1 {printf "%.0f", $1/1024/1024}' || true)"
    zram_mb="${zram_mb:-0}"
    say "zram in use ${zram_mb} MB"
  fi

# Count what the user actually runs.
app_count=0
if command -v aio >/dev/null 2>&1; then
  app_count="$(AIO_STATE=/var/lib/aio aio apps 2>/dev/null | grep -cE '^(wine|darling|native|[a-z0-9-]+ )' || true)"
  app_count="${app_count:-0}"
fi
say "registered applications ${app_count}"

json() {
  printf '{\n'
  printf '  "session": "%s",\n' "${SESSION}"
  printf '  "total_mb": %d,\n' "${total_mb}"
  printf '  "idle_used_mb": %d,\n' "${used_mb}"
  printf '  "zram_mb": %d,\n' "${zram_mb}"
  printf '  "apps": %d,\n' "${app_count}"
  printf '  "target_mb": %d,\n' "${TARGET_MB}"
  printf '  "passed": %s\n' "$( [[ "${used_mb}" -le "${TARGET_MB}" ]] && echo true || echo false )"
  printf '}\n'
}

if [[ -n "${JSON_OUT}" ]]; then
  json >"${JSON_OUT}"
  say "wrote ${JSON_OUT}"
else
  json
fi

if [[ "${used_mb}" -gt "${TARGET_MB}" ]]; then
  fail "idle memory ${used_mb} MB exceeds target ${TARGET_MB} MB"
fi

say "PASS: idle memory within target"
