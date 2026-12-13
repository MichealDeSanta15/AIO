#!/usr/bin/env bash
# shellcheck shell=bash
# aio -- cross-ecosystem build: one tree, three targets.
#
# The point of this command is that it does not exist anywhere else: a single
# machine produces a Linux ELF, a Windows PE and a macOS Mach-O from the same
# source, so all three ecosystems can be tested without a second machine.

# Toolchain reference per target: <env var prefix>|<compiler candidates>
_toolchain_for() {
  case "$1" in
    elf)   printf '%s|%s' "AIO_CC"       "cc gcc clang" ;;
    pe)    printf '%s|%s' "AIO_CC_PE"    "x86_64-w64-mingw32-gcc clang" ;;
    macho) printf '%s|%s' "AIO_CC_MACHO" "x86_64-apple-darwin23-clang clang" ;;
    *)     return 1 ;;
  esac
}

_target_description() {
  case "$1" in
    elf)   printf 'Linux (ELF)' ;;
    pe)    printf 'Windows (PE)'  ;;
    macho) printf 'macOS (Mach-O)' ;;
  esac
}

# Compilers that can emit a target without a per-ecosystem toolchain.
# zig ships its own libc and linker for all three, which is why it is preferred:
# one binary covers the whole matrix.
resolve_compiler() {
  local target="$1" spec envvar candidates cc
  spec="$(_toolchain_for "${target}")" || return 1
  IFS='|' read -r envvar candidates <<<"${spec}"

  # An explicit override always wins.
  local override="${!envvar:-}"
  if [[ -n "${override}" ]]; then
    if have "${override}"; then printf '%s' "${override}"; return 0; fi
    return 1
  fi

  # zig first: it covers every target with no extra packages.
  if have zig; then
    case "${target}" in
      elf)   printf 'zig cc -target x86_64-linux-gnu' ;;
      pe)    printf 'zig cc -target x86_64-windows-gnu' ;;
      macho) printf 'zig cc -target x86_64-macos-none' ;;
    esac
    return 0
  fi

  for cc in ${candidates}; do
    if have "${cc}"; then
      # `clang` needs an explicit target triple to emit a foreign object.
      case "${target}" in
        pe)    [[ "${cc}" == "clang" ]] && cc="clang --target=x86_64-w64-windows-gnu" ;;
        macho) [[ "${cc}" == "clang" ]] && cc="clang --target=x86_64-apple-darwin23" ;;
      esac
      printf '%s' "${cc}"
      return 0
    fi
  done
  return 1
}

_build_toolchain_table() {
  printf '%s%-9s %-16s %-44s %s%s\n' \
    "${C_BOLD}" "TARGET" "ECOSYSTEM" "COMPILER" "STATUS" "${C_RESET}"
  printf '%s\n' "$(printf '%.0s-' {1..86})"

  local t cc status
  for t in elf pe macho; do
    if cc="$(resolve_compiler "${t}")"; then
      status="${C_GREEN}ready${C_RESET}"
    else
      cc="-"
      status="${C_YELLOW}not installed${C_RESET}"
    fi
    printf '%-9s %-16s %-44.44s %s\n' "${t}" "$(_target_description "${t}")" "${cc}" "${status}"
  done

  printf '\n'
  if have zig; then
    printf '  %szig provides all three targets from one binary.%s\n' "${C_DIM}" "${C_RESET}"
  else
    printf '  %sInstall zig for all three targets at once: aio install zig%s\n' "${C_DIM}" "${C_RESET}"
    printf '  %sOr per-ecosystem: mingw-w64-gcc for PE, osxcross for Mach-O.%s\n' "${C_DIM}" "${C_RESET}"
  fi
}

cmd_build() {
  local targets=() lang="" srcdir="." outdir="./build"
  local explicit=0

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --target) targets+=("$2"); explicit=1; shift 2 ;;
      --all)    targets=(elf pe macho); explicit=1; shift ;;
      --lang)   lang="$2"; shift 2 ;;
      --out)    outdir="$2"; shift 2 ;;
      --list)   _build_toolchain_table; return 0 ;;
      -h|--help)
        cat <<'EOF'
aio build -- one source tree, three ecosystems

USAGE
  aio build [--target elf|pe|macho]... [--all] [--lang c|cpp|rust|go]
            [--out DIR] [SOURCE_DIR]

EXAMPLES
  aio build --all                 build every target the machine supports
  aio build --target pe           only the Windows binary
  aio build --lang rust --all     cross-compile a Rust project
  aio build --list                show which toolchains are available

ENVIRONMENT
  AIO_CC        compiler for the Linux target
  AIO_CC_PE     compiler for the Windows target
  AIO_CC_MACHO  compiler for the macOS target
EOF
        return 0
        ;;
      -*) die "unknown option '$1'" "aio build --help" ;;
      *)  srcdir="$1"; shift ;;
    esac
  done

  [[ -d "${srcdir}" ]] || die "no such directory: ${srcdir}"
  srcdir="$(cd -- "${srcdir}" && pwd)"

  [[ "${explicit}" -eq 1 ]] || targets=(elf pe macho)

  if [[ -z "${lang}" ]]; then
    if [[ -f "${srcdir}/Cargo.toml" ]];            then lang=rust
    elif [[ -f "${srcdir}/go.mod" ]];              then lang=go
    elif compgen -G "${srcdir}/*.cpp" >/dev/null;  then lang=cpp
    elif compgen -G "${srcdir}/*.c" >/dev/null;    then lang=c
    else
      die "cannot detect the project language in ${srcdir}" \
          "pass --lang explicitly"
    fi
  fi

  printf '%sBuilding %s project%s\n' "${C_BOLD}" "${lang}" "${C_RESET}"
  printf '  source: %s\n' "${srcdir}"
  printf '  output: %s\n\n' "${outdir}"

  mkdir -p "${outdir}"

  local t ok=0 skipped=0 failed=0
  for t in "${targets[@]}"; do
    _toolchain_for "${t}" >/dev/null 2>&1 \
      || die "unknown target '${t}'" "valid targets: elf, pe, macho"

    if ! resolve_compiler "${t}" >/dev/null 2>&1; then
      warn "skipping ${t}: no $(printf '%s' "$(_target_description "${t}")") toolchain"
      skipped=$((skipped + 1))
      continue
    fi

    step "Building ${t} ($(_target_description "${t}"))"
    if "build_${lang}" "${srcdir}" "${t}" "${outdir}"; then
      ok=$((ok + 1))
    else
      failed=$((failed + 1))
    fi
  done

  printf '\n'
  printf '  %s%d built%s  %s%d skipped%s  %s%d failed%s\n' \
    "${C_GREEN}" "${ok}" "${C_RESET}" \
    "${C_YELLOW}" "${skipped}" "${C_RESET}" \
    "${C_RED}" "${failed}" "${C_RESET}"

  [[ "${failed}" -eq 0 ]] || return 1
  [[ "${ok}" -gt 0 ]] || die "nothing was built" "install a cross toolchain: aio build --list"
  return 0
}

# --- language backends -----------------------------------------------------

_output_name() {
  local srcdir="$1" target="$2"
  local stem
  stem="$(basename "${srcdir}")"
  case "${target}" in
    pe) printf '%s.exe' "$(slug "${stem}")" ;;
    *)  printf '%s' "$(slug "${stem}")" ;;
  esac
}

build_c() {
  local srcdir="$1" target="$2" outdir="$3"
  local cc out
  cc="$(resolve_compiler "${target}")" || return 1
  out="${outdir}/$(basename "${target}")/$(_output_name "${srcdir}" "${target}")"
  mkdir -p "$(dirname "${out}")"

  # shellcheck disable=SC2086
  ${cc} -O2 -Wall -Wextra -o "${out}" "${srcdir}"/*.c -lm
  ok "wrote ${out}"
}

build_cpp() {
  local srcdir="$1" target="$2" outdir="$3"
  local cc out
  cc="$(resolve_compiler "${target}")" || return 1
  out="${outdir}/$(basename "${target}")/$(_output_name "${srcdir}" "${target}")"
  mkdir -p "$(dirname "${out}")"

  # shellcheck disable=SC2086
  ${cc} -O2 -Wall -Wextra -std=c++17 -o "${out}" "${srcdir}"/*.cpp -lm
  ok "wrote ${out}"
}

build_rust() {
  local srcdir="$1" target="$2" outdir="$3"
  have cargo || { warn "cargo not installed"; return 1; }

  # Rust triples differ per ecosystem; these are the common ones.
  local triple
  case "${target}" in
    elf)   triple="$(rustc -vV | awk '/^host:/ {print $2}')" ;;
    pe)    triple="x86_64-pc-windows-gnu" ;;
    macho) triple="x86_64-apple-darwin" ;;
  esac

  if [[ "${target}" != "elf" ]]; then
    local installed_targets
    installed_targets="$(rustup target list --installed 2>/dev/null || true)"
    if ! grep -qx "${triple}" <<<"${installed_targets}"; then
      warn "rust target ${triple} not installed"
      hint "  rustup target add ${triple}"
      return 1
    fi
  fi

  ( cd "${srcdir}" && cargo build --release --target "${triple}" )
  ok "wrote ${srcdir}/target/${triple}/release/"
}

build_go() {
  local srcdir="$1" target="$2" outdir="$3"
  have go || { warn "go not installed"; return 1; }

  # Go cannot emit Mach-O or PE for cgo-free builds without a cross toolchain,
  # but GOOS/GOARCH covers pure-Go programs completely.
  local goos goarch
  case "${target}" in
    elf)   goos=linux;  goarch=amd64 ;;
    pe)    goos=windows; goarch=amd64 ;;
    macho) goos=darwin; goarch=amd64 ;;
  esac

  local out
  out="${outdir}/${target}/$(_output_name "${srcdir}" "${target}")"
  mkdir -p "$(dirname "${out}")"

  ( cd "${srcdir}" && GOOS="${goos}" GOARCH="${goarch}" CGO_ENABLED=0 \
      go build -trimpath -ldflags "-s -w" -o "${out}" ./... )
  ok "wrote ${out}"
}
