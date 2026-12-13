#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- application registry.
#
# One registry describes every installed application, whatever its origin.
# Format: JSON Lines, one object per application. Append-only in spirit;
# rewrites go through a temp file + rename so a crash cannot corrupt it.
#
#   {"id":"steam","name":"Steam","source":"wine",
#    "exec":"~/.aio/wine/steam/drive_c/...","prefix":"...",
#    "icon":"steam","version":"1.0","installed":"2026-12-13T...",
#    "sandbox":"default"}

# Minimal JSON string escaping for the no-jq path.
_json_esc() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g'
}

registry_file()  { printf '%s/apps.jsonl' "$(aio_state_dir)"; }

registry_touch() {
  local f
  f="$(registry_file)"
  [[ -f "${f}" ]] || : >"${f}"
}

# Field extraction without jq: works because our writer emits a stable order.
# The sed path also has to undo JSON escaping, which matters because Windows
# paths are full of backslashes.
#
# Always returns 0 with possibly-empty output: one corrupt registry line must
# not abort every command. jq exits non-zero on malformed JSON, and a failed
# assignment from a command substitution would take the whole process down.
_json_field() {
  local line="$1" key="$2" out=""
  if have jq; then
    out="$(printf '%s' "${line}" | jq -r --arg k "${key}" '.[$k] // empty' 2>/dev/null || true)"
  else
    out="$(printf '%s' "${line}" \
      | sed -n "s/.*\"${key}\":\"\([^\"]*\)\".*/\1/p" \
      | sed -e 's/\\\\/\x01/g' -e 's/\\"/"/g' -e 's/\x01/\\/g' 2>/dev/null || true)"
  fi
  printf '%s' "${out}"
  return 0
}

# registry_json <id> <name> <source> <exec> <prefix> <icon> <version> <sandbox>
registry_json() {
  local id="$1" name="$2" source="$3" exec_="$4" prefix="$5"
  local icon="$6" version="$7" sandbox="$8"
  if have jq; then
    jq -cn \
      --arg id "${id}" --arg name "${name}" --arg source "${source}" \
      --arg exec "${exec_}" --arg prefix "${prefix}" --arg icon "${icon}" \
      --arg version "${version}" --arg sandbox "${sandbox}" \
      --arg installed "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{id:$id,name:$name,source:$source,exec:$exec,prefix:$prefix,
        icon:$icon,version:$version,sandbox:$sandbox,installed:$installed}'
  else
    printf '{"id":"%s","name":"%s","source":"%s","exec":"%s","prefix":"%s","icon":"%s","version":"%s","sandbox":"%s","installed":"%s"}\n' \
      "$(_json_esc "${id}")" "$(_json_esc "${name}")" "$(_json_esc "${source}")" \
      "$(_json_esc "${exec_}")" "$(_json_esc "${prefix}")" "$(_json_esc "${icon}")" \
      "$(_json_esc "${version}")" "$(_json_esc "${sandbox}")" \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  fi
}

# registry_add -- add or replace an entry by id.
registry_add() {
  local id="$1"; shift
  registry_touch
  local f tmp
  f="$(registry_file)"
  tmp="${f}.tmp.$$"

  # Drop any existing entry with this id, then append the new one.
  if [[ -s "${f}" ]]; then
    grep -v "\"id\":\"${id}\"" "${f}" >"${tmp}" || : >"${tmp}"
  else
    : >"${tmp}"
  fi
  registry_json "${id}" "$@" >>"${tmp}"
  mv "${tmp}" "${f}"
}

# registry_get <id> -> prints the JSON line, or nothing.
# Always returns 0: callers assign the result, and a failed assignment would
# abort the whole command under `set -e`.
registry_get() {
  local id="$1" f
  f="$(registry_file)"
  [[ -f "${f}" ]] || return 0
  grep "\"id\":\"${id}\"" "${f}" 2>/dev/null | tail -n 1 || true
  return 0
}

registry_has() {
  [[ -n "$(registry_get "$1")" ]]
}

# registry_remove <id> -> 0 if removed
registry_remove() {
  local id="$1" f tmp
  f="$(registry_file)"
  [[ -f "${f}" ]] || return 1
  registry_has "${id}" || return 1
  tmp="${f}.tmp.$$"
  grep -v "\"id\":\"${id}\"" "${f}" >"${tmp}" || : >"${tmp}"
  mv "${tmp}" "${f}"
  return 0
}

# registry_all -> one JSON line per app.
registry_all() {
  local f
  f="$(registry_file)"
  [[ -f "${f}" ]] && cat "${f}"
  return 0
}

# registry_field <id> <field>
registry_field() {
  local line
  line="$(registry_get "$1")"
  [[ -n "${line}" ]] || return 1
  _json_field "${line}" "$2"
}

# Collapse a string to letters and digits only, for forgiving lookups.
# "Test App" and "test-app" and "testapp" all become "testapp".
alnum_key() { printf '%s' "$1" | tr -d -- '-_.[:space:]' | tr '[:upper:]' '[:lower:]'; }

# registry_find_by_name <name> -> id, exact, prefix, or normalised match.
# Always returns 0 so callers under `set -e` are not killed by a miss.
registry_find_by_name() {
  local want raw
  raw="$(lower "$1")"
  want="$(alnum_key "$1")"

  local id name id_key name_key hit='' soft=''
  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    id="$(_json_field "${line}" id)"
    name="$(_json_field "${line}" name)"
    id_key="$(alnum_key "${id}")"
    name_key="$(alnum_key "${name}")"

    # Exact, either form.
    if [[ "${id}" == "${raw}" || "$(lower "${name}")" == "${raw}" ||
          "${id_key}" == "${want}" || "${name_key}" == "${want}" ]]; then
      printf '%s' "${id}"; return 0
    fi
    # Prefix, either form.
    if [[ "${id_key}" == "${want}"* || "${name_key}" == "${want}"* ]] && [[ -z "${hit}" ]]; then
      hit="${id}"
    fi
    # Substring, weakest.
    if [[ "${id_key}" == *"${want}"* || "${name_key}" == *"${want}"* ]] && [[ -z "${soft}" ]]; then
      soft="${id}"
    fi
  done < <(registry_all)

  if [[ -n "${hit}" ]]; then printf '%s' "${hit}"
  elif [[ -n "${soft}" ]]; then printf '%s' "${soft}"
  fi
  return 0
}

# Tag an application source for display.
source_tag() {
  case "$1" in
    wine)    printf '%sWINE%s'    "${C_YELLOW}" "${C_RESET}" ;;
    darling) printf '%sDARLING%s' "${C_CYAN}"   "${C_RESET}" ;;
    native)  printf '%sNATIVE%s'  "${C_GREEN}"  "${C_RESET}" ;;
    *)       printf '%s%s%s'      "${C_DIM}" "$1" "${C_RESET}" ;;
  esac
}
