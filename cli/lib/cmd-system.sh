#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- system commands: memory, snapshot, rollback, dev, session, info.

cmd_memory() {
  printf '%sMEMORY%s\n\n' "${C_BOLD}" "${C_RESET}"

  local total avail used cache
  read -r total avail < <(awk '
    /^MemTotal:/     { t=$2 }
    /^MemAvailable:/ { a=$2 }
    END              { printf "%d %d\n", t, a }' /proc/meminfo 2>/dev/null || printf '0 0')

  [[ "${total}" -gt 0 ]] || { warn "cannot read /proc/meminfo"; return 1; }

  used=$(( (total - avail) * 1024 ))
  cache=$(( avail * 1024 ))

  printf '  %-12s %s\n' "TOTAL"  "$(human_bytes $((total * 1024)))"
  printf '  %-12s %s\n' "USED"   "$(human_bytes "${used}")"
  printf '  %-12s %s\n' "CACHE"  "$(human_bytes "${cache}")"

  if have zramctl; then
    local z
    z="$(zramctl --output DATA,COMPR,STREAMS --noheadings 2>/dev/null | awk 'NF{print; exit}')"
    [[ -n "${z}" ]] && printf '  %-12s %s\n' "ZRAM" "${z}"
  fi

  printf '\n%sTOP APPLICATIONS%s\n' "${C_BOLD}" "${C_RESET}"

  if have ps; then
    ps -eo rss,comm --sort=-rss 2>/dev/null \
      | awk 'NR>1 && NR<20 {printf "  %-32s %6.0f MB\n", $2, $1/1024}'
  fi

  printf '\n'
  if [[ "${used}" -gt $((total * 1024 * 85 / 100)) ]]; then
    warn "Memory pressure is high. Close an application or check: aio sandbox <id> --deny network"
  else
    ok "Memory is healthy."
  fi
}

# --- snapshots ------------------------------------------------------------

SNAPSHOT_DIR="/.snapshots"

cmd_snapshot() {
  local label="${1:-manual-$(date +%Y%m%d-%H%M%S)}"

  if ! have btrfs; then
    warn "btrfs tools not available -- snapshot skipped"
    return 0
  fi

  local mounts
  mounts="$(mount 2>/dev/null || true)"
  if ! grep -q ' / .*btrfs' <<<"${mounts}"; then
    warn "root is not btrfs -- snapshot skipped"
    hint "AIO images use btrfs; this system does not."
    return 0
  fi

  local dest="${SNAPSHOT_DIR}/${label}"
  step "Taking snapshot ${label}"
  mkdir -p "${SNAPSHOT_DIR}"

  if btrfs subvolume snapshot -r / "${dest}" >/dev/null 2>&1; then
    ok "Snapshot created: ${dest}"
    audit "snapshot.create" "-" "${label}"
  else
    warn "snapshot failed (need root?)"
    return 1
  fi
}

cmd_rollback() {
  local label="${1:-}"

  if ! have btrfs; then die "btrfs not available" "rollback requires btrfs"; fi

  if [[ -z "${label}" ]]; then
    step "Available snapshots"
    btrfs subvolume list -o / 2>/dev/null | awk '{print "  " $NF}' || true
    find "${SNAPSHOT_DIR}" -mindepth 1 -maxdepth 1 -printf '  %f\n' 2>/dev/null || true
    printf '\n'
    hint "Run: aio rollback <label>"
    return 0
  fi

  local src="${SNAPSHOT_DIR}/${label}"
  [[ -d "${src}" ]] || die "no snapshot named '${label}'" "aio rollback"

  confirm "Roll the system back to '${label}'?" || { info "Cancelled."; return 0; }

  step "Snapshotting current state as pre-rollback"
  btrfs subvolume snapshot -r / "${SNAPSHOT_DIR}/pre-rollback" >/dev/null 2>&1 || true

  step "Scheduling rollback to ${label}"
  hint "Marking the target subvolume as the default for the next boot."

  if have btrfs; then
    local subid
    subid="$(btrfs subvolume list / 2>/dev/null | awk -v p="${label}" '$NF ~ p {print $2; exit}')"
    if [[ -n "${subid}" ]]; then
      if btrfs subvolume set-default "${subid}" /; then
        ok "Rollback scheduled. Reboot to apply."
      else
        warn "could not set default subvolume (need root?)"
      fi
    else
      warn "snapshot subvolume id not found; manual recovery required"
      hint "See docs/05-roadmap.md M4 for the full procedure."
    fi
  fi
}

# --- developer mode -------------------------------------------------------

cmd_dev() {
  local action="${1:-status}"

  case "${action}" in
    on)
      confirm "Enable developer mode? Signing checks and sandbox limits are relaxed." \
        || { info "Cancelled."; return 0; }
      mkdir -p "$(aio_state_dir)"
      date -u +%Y-%m-%dT%H:%M:%SZ >"$(aio_state_dir)/dev-mode"
      audit "devmode.on" "-" "user"
      warn "Developer mode is ON. This is logged and shown in the session banner."
      ;;
    off)
      rm -f "$(aio_state_dir)/dev-mode"
      audit "devmode.off" "-" "user"
      ok "Developer mode is OFF."
      ;;
    status|"")
      if [[ -f "$(aio_state_dir)/dev-mode" ]]; then
        warn "Developer mode is ON (since $(cat "$(aio_state_dir)/dev-mode"))"
        hint "Turn it off with: aio dev off"
      else
        ok "Developer mode is off."
      fi
      ;;
    *)
      die "unknown dev action '${action}'" "aio dev on|off|status"
      ;;
  esac
}

# --- session --------------------------------------------------------------

cmd_session() {
  local want="${1:-}"

  if [[ -z "${want}" ]]; then
    printf 'Current session: %s\n' "${XDG_CURRENT_DESKTOP:-unknown}"
    printf '\nAvailable:\n'
    printf '  full   KDE Plasma 6   (around 1.0 GB idle)\n'
    printf '  lite   Hyprland       (under 400 MB idle)\n'
    return 0
  fi

  case "${want}" in
    full)  info "Set your session to Plasma at the login screen, or run: aio session full" ;;
    lite)  info "Set your session to Hyprland at the login screen, or run: aio session lite" ;;
    *)     die "unknown session '${want}'" "full or lite" ;;
  esac

  if have systemctl; then
    mkdir -p /var/lib/aio
    printf '%s\n' "${want}" >/var/lib/aio/session 2>/dev/null || true
  fi
}

# --- info -----------------------------------------------------------------

cmd_info() {
  printf '%sAIO%s %s\n\n' "${C_BOLD}${C_CYAN}" "${C_RESET}" "${AIO_VERSION}"

  printf '  %-16s %s\n' "system"    "$(. /etc/os-release 2>/dev/null && printf '%s' "${PRETTY_NAME:-unknown}")"
  printf '  %-16s %s\n' "kernel"    "$(uname -r)"
  printf '  %-16s %s\n' "machine"   "$(uname -m)"
  printf '  %-16s %s\n' "session"   "${XDG_CURRENT_DESKTOP:-${XDG_SESSION_TYPE:-unknown}}"
  printf '  %-16s %s\n' "registry"  "$(registry_file)"
  printf '  %-16s %s\n' "windows"   "$(wine_available && first_line wine --version || printf 'not installed')"
  printf '  %-16s %s\n' "macOS"     "$(darling_available && printf 'darling available' || printf 'not installed')"
  printf '  %-16s %s\n' "sandbox"   "$(have bwrap && printf 'bubblewrap' || printf 'unavailable')"

  local count
  count="$(registry_all | wc -l)"
  printf '  %-16s %s\n' "apps"      "${count}"

  if [[ -f "$(aio_state_dir)/dev-mode" ]]; then
    printf '\n'
    warn "Developer mode is ON."
  fi
}
