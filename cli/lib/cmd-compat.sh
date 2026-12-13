#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- compatibility database.
#
# One place that answers "will this work?" before the user downloads anything.
# The database is a shipped JSON file, extended by the community.

COMPAT_DB="${AIO_COMPAT_DB:-/usr/share/aio/compat.db.json}"

compat_db_path() {
  if [[ -f "${COMPAT_DB}" ]]; then printf '%s' "${COMPAT_DB}"; return 0; fi
  # Fall back to the source tree when running from a checkout.
  local local_db="${AIO_ROOT}/../configs/aio/compat.db.json"
  [[ -f "${local_db}" ]] && { printf '%s' "${local_db}"; return 0; }
  return 1
}

compat_rating_colour() {
  case "$1" in
    platinum) printf '%s' "${C_GREEN}" ;;
    gold)     printf '%s' "${C_GREEN}" ;;
    silver)   printf '%s' "${C_YELLOW}" ;;
    bronze)   printf '%s' "${C_YELLOW}" ;;
    broken)   printf '%s' "${C_RED}" ;;
    *)        printf '%s' "${C_DIM}" ;;
  esac
}

cmd_compat() {
  local query="${1:-}"

  if [[ "${query}" == "--help" || "${query}" == "-h" ]]; then
    cat <<'EOF'
aio compat -- what runs, and how well

USAGE
  aio compat [QUERY]        look up an application
  aio compat --stats        summary of the database
  aio compat --broken       everything known not to work, and why

RATINGS
  platinum  indistinguishable from the original platform
  gold      fully usable
  silver    usable with quirks
  bronze    runs, but limited
  broken    does not run, and here is why

The database lives at /usr/share/aio/compat.db.json and is extended by
contributions to the AIO repository.
EOF
    return 0
  fi

  local db
  db="$(compat_db_path)" || die "compatibility database not found" \
    "expected at ${COMPAT_DB}"

  if ! have jq; then
    warn "jq is required to read the compatibility database"
    hint "install it with: aio install jq"
    return 1
  fi

  case "${query}" in
    "")
      step "Known applications"
      jq -r '.entries[] | "\(.app)\t\(.source)\t\(.rating)"' "${db}" \
        | sort | while IFS=$'\t' read -r app source rating; do
            printf '  %b%-6s%b %-34s %s\n' \
              "$(compat_rating_colour "${rating}")" "${rating}" "${C_RESET}" \
              "${app}" "${source}"
          done
      ;;

    --submit)
      info "To report compatibility results, open a pull request against"
      info "  configs/aio/compat.db.json"
      info "with one entry:"
      cat <<'EOF'

  {
    "app": "Application Name",
    "source": "wine",
    "rating": "silver",
    "notes": "What works, what does not, in plain language.",
    "fixes": ["aio sandbox appname --allow network"]
  }
EOF
      ;;

    --stats)
      step "Compatibility database summary"
      jq -r '
        "  total      \(.entries | length)",
        "",
        (.entries | group_by(.rating)[] | "  \(.[0].rating | . + (" " * (10 - length))) \(length)")
      ' "${db}"
      printf '\n'
      jq -r '(.entries | group_by(.source)[] | "  \(.[0].source)  \(length)")' "${db}"
      ;;

    --broken)
      step "Known not to work"
      jq -r '.entries[] | select(.rating=="broken") | "  \(.app)\n    \(.notes)"' "${db}"
      ;;

    *)
      local found
      found="$(jq -r --arg q "$(lower "${query}")" '
        .entries[]
        | select((.app | ascii_downcase | contains($q))
                 or (.notes | ascii_downcase | contains($q)))
        | "\(.app)|\(.source)|\(.rating)|\(.notes)|\(.fixes | join("; "))"
      ' "${db}")"

      if [[ -z "${found}" ]]; then
        hint "Nothing in the database matches '${query}'."
        hint "Try installing it and reporting the result: aio compat --submit"
        return 0
      fi

      while IFS='|' read -r app source rating notes fixes; do
        printf '%b%s%b  %s\n' \
          "$(compat_rating_colour "${rating}")" "${rating}" "${C_RESET}" "${app}"
        printf '  engine   %s\n' "${source}"
        printf '  %s\n' "${notes}"
        [[ -n "${fixes}" ]] && printf '  fixes    %s\n' "${fixes}"
        printf '\n'
      done <<<"${found}"
      ;;
  esac
}

# Prediction used at install time, before anything is downloaded.
compat_predict() {
  local name="$1" source="$2"
  local db
  db="$(compat_db_path)" || return 0
  have jq || return 0

  local row
  row="$(jq -r --arg q "$(lower "${name}")" --arg s "${source}" '
    .entries[]
    | select((.app | ascii_downcase | contains($q)) and (.source == $s))
    | "\(.rating)|\(.notes)"
  ' "${db}" 2>/dev/null | head -n 1 || true)"

  [[ -n "${row}" ]] || return 0

  local rating notes
  IFS='|' read -r rating notes <<<"${row}"
  printf '\n'
  printf '  Known compatibility: %b%s%b\n' \
    "$(compat_rating_colour "${rating}")" "${rating}" "${C_RESET}"
  printf '  %s\n' "${notes}"
  printf '\n'
}
