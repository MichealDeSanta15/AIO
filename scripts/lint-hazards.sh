#!/usr/bin/env bash
# Static guards for failure modes that appear only on GNU userland.
#
# These all bit us in CI while passing locally on MSYS, so they are checked
# mechanically rather than remembered. Each check documents the failure it
# prevents. Add `# hazard-ok` to a line to suppress a deliberate exception.
#
# Usage: ./scripts/lint-hazards.sh

set -o errexit
set -o nounset
set -o pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

FILES=(cli/aio cli/lib/*.sh scripts/*.sh tests/*.sh)
problems=0

fail() {
  printf '  HAZARD  %s\n' "$*" >&2
  problems=$((problems + 1))
}

# Emit only lines that do not opt out.
scan() {
  local pattern="$1"
  grep -n -E "${pattern}" "${FILES[@]}" 2>/dev/null \
    | grep -v 'hazard-ok' \
    | grep -v 'lint-hazards' || true
}

printf 'checking for portability hazards\n\n'

# 1. `| head -n 1` without `|| true`.
#    head exits after one line, the writer gets SIGPIPE, pipefail reports
#    failure, and an assignment from a failed command substitution aborts the
#    whole command under `set -e`. Silent death with no message.
while IFS= read -r hit; do
  case "${hit}" in
    *'|| true'*) continue ;;
  esac
  fail "pipe into 'head -n 1' without '|| true' (SIGPIPE aborts under set -e): ${hit}"
done < <(scan '\|[[:space:]]*head[[:space:]]+-n?[[:space:]]*1([^0-9]|$)')

# 2. `grep -q` fed by a pipeline.
#    Same race in the other direction: when grep exits early the writer gets
#    SIGPIPE, pipefail makes the pipeline fail, and an `if` takes the wrong
#    branch even though the pattern matched.
while IFS= read -r hit; do
  fail "'grep -q' downstream of a pipe gives a wrong answer under pipefail: ${hit}"
done < <(scan '(^|[^|])\|[[:space:]]*grep[[:space:]]+-[a-zA-Z]*q')

# 3. Command substitution inside a `local` declaration.
#    `local x="$(cmd)"` always succeeds, hiding a failure from `set -e`.
while IFS= read -r hit; do
  fail "assignment hides failure: declare first, then assign: ${hit}"
done < <(scan '^[[:space:]]*local[[:space:]]+[A-Za-z_][A-Za-z0-9_]*="\$\(')

# 4. Non-ASCII characters. They break on consoles with a legacy code page and
#    make string comparisons fragile.
while IFS= read -r hit; do
  fail "non-ASCII character: ${hit}"
done < <(grep -n -P '[^\x00-\x7F]' "${FILES[@]}" 2>/dev/null \
         | grep -v 'hazard-ok' || true)

# 5. Scripts must be executable in the git index.
while IFS= read -r hit; do
  fail "not executable in the git index (run scripts/fix-exec-bits.sh): ${hit}"
done < <(git ls-files -s 2>/dev/null \
         | awk '$1 != "100755" && ($4 ~ /\.sh$/ || $4 == "cli/aio") {print $4}' || true)

# 6. Workflow YAML with a `run: |` block containing unindented lines.
#    A single line at column 0 ends the block scalar, and GitHub then rejects
#    the whole workflow: the run shows as failed with no jobs at all, and the
#    error is not visible from the API. This check catches that exact mistake.
check_workflows() {
  local wf indent line n=0
  for wf in .github/workflows/*.yml .github/workflows/*.yaml; do
    [[ -f "${wf}" ]] || continue
    n=0
    indent=""
    while IFS= read -r line; do
      n=$((n + 1))
      if [[ -z "${indent}" ]]; then
        if printf '%s' "${line}" | grep -qE '^[[:space:]]*(run|script):[[:space:]]*\|'; then
          indent="$(( $(printf '%s' "${line}" | sed 's/[^ ].*//' | wc -c) - 1 + 2 ))"
        fi
        continue
      fi
      # A blank line does not end a block scalar; anything else must be
      # indented at least as far as the block.
      if [[ -z "${line}" ]]; then continue; fi
      local lead
      lead="$(( $(printf '%s' "${line}" | sed 's/[^ ].*//' | wc -c) - 1 ))"
      if [[ "${lead}" -lt "${indent}" ]]; then
        # Dedented: the block ended. If the line looks like shell, it is a bug.
        if [[ "${indent}" -gt 0 ]] && printf '%s' "${line}" | grep -qE '^[A-Za-z"$\{\[#]'; then
          fail "unindented command after a run block in ${wf}:${n} (ends the YAML block scalar)"
        fi
        indent=""
      fi
    done <"${wf}"
  done
}
check_workflows

printf '\n'
if [[ "${problems}" -eq 0 ]]; then
  printf 'no hazards found (%d files checked)\n' "${#FILES[@]}"
  exit 0
fi

printf '%d hazard(s) found\n' "${problems}" >&2
exit 1