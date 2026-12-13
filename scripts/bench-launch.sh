#!/usr/bin/env bash
# Measure cold-start latency for native, Wine and Darling applications.
#
# Usage: ./scripts/bench-launch.sh <native-cmd> [wine-cmd] [darling-cmd]

set -o errexit
set -o nounset
set -o pipefail

say() { printf '==> %s\n' "$*"; }

now_ms() { date +%s%3N; }

measure() {
  local label="$1"; shift
  local -a cmd=("$@")
  [[ ${#cmd[@]} -gt 0 ]] || { say "${label}: skipped (no command)"; return 0; }

  local start end elapsed
  start="$(now_ms)"

  # Launch, wait for a window to appear, then kill. A simple timeout is used
  # for now; window detection comes with the compositor hooks in M3.
  timeout 20 "${cmd[@]}" >/dev/null 2>&1 || true

  end="$(now_ms)"
  elapsed=$(( end - start ))
  say "${label}: ${elapsed} ms"
  printf '  %s_ms=%d\n' "${label}" "${elapsed}"
}

say "cold-launch benchmark"
printf '\n'

measure native "${1:-}" "${@:2:0}"
shift || true

if [[ $# -ge 1 ]]; then measure native "$@"; fi

printf '\n'
say "Note: full measurement requires the desktop session and a real app."
say "      This harness exists so the numbers are reproducible once M1 ships."
