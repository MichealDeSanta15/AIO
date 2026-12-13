#!/usr/bin/env bash
# Verify that applications are launched inside the intended sandbox.
#
# Approach: substitute a `bwrap` stub that records its arguments, then assert on
# what the CLI really passed. Nothing is inferred and nothing is executed by the
# stub, so the test behaves identically on every platform -- an earlier version
# tried to locate the inner command heuristically and gave different answers on
# GNU and MSYS.
#
# A security claim that is not tested is a security claim that will regress.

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
export DISPLAY=:0
export WAYLAND_DISPLAY=wayland-0
export XDG_RUNTIME_DIR="${TESTDIR}/run"
# Never wait for a human: this suite runs unattended, including in CI.
export AIO_ASSUME_YES=1
mkdir -p "${AIO_STATE}" "${HOME}" "${XDG_RUNTIME_DIR}" "${HOME}/.local/bin"

STUBDIR="${TESTDIR}/stubs"
mkdir -p "${STUBDIR}"
ARGLOG="${TESTDIR}/bwrap-args"
EXECLOG="${TESTDIR}/exec-log"

pass=0
fail=0
ok_() { printf '  ok    %s\n' "$*"; pass=$((pass + 1)); }
no_() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

# --- assertion helpers -----------------------------------------------------

# Exact single argument.
assert_arg() {
  local name="$1" needle="$2"
  if grep -qx -F -- "${needle}" "${ARGLOG}" 2>/dev/null; then ok_ "${name}"
  else no_ "${name}"; printf '        missing argument: %s\n' "${needle}"; fi
}

refute_arg() {
  local name="$1" needle="$2"
  if grep -qx -F -- "${needle}" "${ARGLOG}" 2>/dev/null; then
    no_ "${name}"; printf '        forbidden argument present: %s\n' "${needle}"
  else ok_ "${name}"; fi
}

# Any argument containing the value.
assert_value() {
  local name="$1" needle="$2"
  if grep -q -F -- "${needle}" "${ARGLOG}" 2>/dev/null; then ok_ "${name}"
  else no_ "${name}"; printf '        missing value: %s\n' "${needle}"; fi
}

# A mount pair: <flag> followed by <source> <target>. The target is what matters.
bind_targets() {
  awk '
    /^--(ro-|dev-)?bind$/ { want=1; n=0; next }
    want==1 { src=$0; want=2; next }
    want==2 { print $0; want=0; next }
  ' "${ARGLOG}" 2>/dev/null || true
}

BOUND="${TESTDIR}/bound-targets"

assert_bound() {
  local name="$1" path="$2"
  bind_targets >"${BOUND}"
  if grep -qx -F -- "${path}" "${BOUND}"; then ok_ "${name}"
  else no_ "${name}"; printf '        not bound: %s\n' "${path}"; fi
}

refute_bound() {
  local name="$1" path="$2"
  bind_targets >"${BOUND}"
  if grep -qx -F -- "${path}" "${BOUND}"; then
    no_ "${name}"; printf '        bound but should not be: %s\n' "${path}"
  else ok_ "${name}"; fi
}

# The final argument is the command the sandbox would execute.
assert_last() {
  local name="$1" expected="$2"
  local last=""
  [[ -s "${ARGLOG}" ]] && last="$(tail -n 1 "${ARGLOG}")"
  if [[ "${last}" == "${expected}" ]]; then ok_ "${name}"
  else no_ "${name}"; printf '        expected last argument %s, got %s\n' "${expected}" "${last}"; fi
}

printf 'aio sandbox tests\n\n'

# --- stubs -----------------------------------------------------------------
cat >"${STUBDIR}/bwrap" <<STUB
#!/usr/bin/env bash
: >"${ARGLOG}"
for a in "\$@"; do printf '%s\n' "\$a" >>"${ARGLOG}"; done
exit 0
STUB
chmod +x "${STUBDIR}/bwrap"

for tool in wine wineboot; do
  cat >"${STUBDIR}/${tool}" <<STUB
#!/usr/bin/env bash
printf '${tool} %s\n' "\$*" >>"${EXECLOG}"
exit 0
STUB
  chmod +x "${STUBDIR}/${tool}"
done

cat >"${STUBDIR}/darling" <<STUB
#!/usr/bin/env bash
printf 'darling %s\n' "\$*" >>"${EXECLOG}"
exit 0
STUB
chmod +x "${STUBDIR}/darling"

export PATH="${STUBDIR}:${PATH}"

# --- fixtures --------------------------------------------------------------
MACAPP="${HOME}/.aio/darling/prefix/Applications/Mac.app"
mkdir -p "${HOME}/.aio/wine/winapp" "${MACAPP}/Contents/MacOS"
printf '#!/bin/sh\ntrue\n' >"${MACAPP}/Contents/MacOS/Mac"
chmod +x "${MACAPP}/Contents/MacOS/Mac"

cat >"${AIO_STATE}/apps.jsonl" <<EOF
{"id":"winapp","name":"Win App","source":"wine","exec":"C:\\\\winapp.exe","prefix":"${HOME}/.aio/wine/winapp","icon":"winapp","version":"1.0","sandbox":"default","installed":"2026-01-01T00:00:00Z"}
{"id":"macapp","name":"Mac App","source":"darling","exec":"${MACAPP}/Contents/MacOS/Mac","prefix":"${MACAPP}","icon":"macapp","version":"1.0","sandbox":"default","installed":"2026-01-01T00:00:00Z"}
{"id":"nativeapp","name":"Native App","source":"native","exec":"/bin/echo","prefix":"/tmp","icon":"nativeapp","version":"1.0","sandbox":"default","installed":"2026-01-01T00:00:00Z"}
{"id":"openapp","name":"Open App","source":"wine","exec":"C:\\\\open.exe","prefix":"${HOME}/.aio/wine/openapp","icon":"openapp","version":"1.0","sandbox":"off","installed":"2026-01-01T00:00:00Z"}
EOF

run_app() { : >"${ARGLOG}"; : >"${EXECLOG}"; "${CLI}" run "$@" >/dev/null 2>&1 </dev/null || true; }

# --- Windows ---------------------------------------------------------------
printf -- '--- windows application ---\n'
run_app winapp

assert_arg   "isolates the user namespace"      "--unshare-user"
assert_arg   "isolates ipc"                     "--unshare-ipc"
assert_arg   "isolates cgroup"                  "--unshare-cgroup"
assert_arg   "starts a fresh session"           "--new-session"
assert_arg   "dies with the desktop session"    "--die-with-parent"
assert_arg   "shares nothing by default"        "--unshare-net"
assert_arg   "mounts the system read-only"      "--ro-bind"
assert_arg   "gives the app a private /tmp"     "--tmpfs"

assert_bound "its own environment is bound"     "${HOME}/.aio/wine/winapp"
assert_bound "the session socket is bound"      "${XDG_RUNTIME_DIR}"

assert_value "the Windows environment is set"   "WINEPREFIX"
assert_value "the environment value is correct" "${HOME}/.aio/wine/winapp"
assert_value "the display server is passed"     "WAYLAND_DISPLAY"
assert_value "wine is the command"              "wine"
assert_last  "the translated Windows path"      'C:\winapp.exe'

printf -- '--- the home directory ---\n'
refute_bound "home is not bound"                "${HOME}"

# --- capability grants -----------------------------------------------------
printf -- '--- granting network and home ---\n'
"${CLI}" sandbox winapp --allow network >/dev/null 2>&1 || true
"${CLI}" sandbox winapp --allow home    >/dev/null 2>&1 || true
run_app winapp

refute_arg   "network is no longer unshared"    "--unshare-net"
assert_bound "home is now bound"                "${HOME}"

printf -- '--- revoking again ---\n'
"${CLI}" sandbox winapp --deny network >/dev/null 2>&1 || true
"${CLI}" sandbox winapp --deny home    >/dev/null 2>&1 || true
run_app winapp

assert_arg   "network is unshared again"        "--unshare-net"
refute_bound "home is unbound again"            "${HOME}"

# --- input monitoring ------------------------------------------------------
printf -- '--- input monitoring ---\n'
if "${CLI}" sandbox winapp --allow input >/dev/null 2>&1; then
  no_ "input monitoring refused outside developer mode"
else
  ok_ "input monitoring refused outside developer mode"
fi

"${CLI}" dev on >/dev/null 2>&1 || true
if "${CLI}" sandbox winapp --allow input >/dev/null 2>&1; then
  ok_ "input monitoring allowed in developer mode"
else
  no_ "input monitoring allowed in developer mode"
fi
"${CLI}" dev off >/dev/null 2>&1 || true
"${CLI}" sandbox winapp --deny input >/dev/null 2>&1 || true

# --- native ----------------------------------------------------------------
printf -- '--- native application ---\n'
run_app nativeapp
assert_arg   "native apps are sandboxed too"    "--unshare-user"
assert_arg   "native apps get a private /tmp"   "--tmpfs"
assert_last  "the native command is last"       "/bin/echo"

# --- macOS -----------------------------------------------------------------
printf -- '--- macOS application ---\n'
run_app macapp
assert_arg   "macOS apps are sandboxed"         "--unshare-user"
assert_arg   "macOS apps cannot reach the net"  "--unshare-net"
assert_bound "the bundle is bound"              "${MACAPP}"
assert_value "darling is the command"           "darling"
assert_last  "the bundle executable is last"    "${MACAPP}/Contents/MacOS/Mac"

# --- sandbox off -----------------------------------------------------------
printf -- '--- sandbox disabled ---\n'
run_app openapp
refute_arg   "no bubblewrap is used"            "--unshare-user"
if grep -q -F "wine" "${EXECLOG}" 2>/dev/null; then
  ok_ "the application really starts without a sandbox"
else
  no_ "the application really starts without a sandbox"
fi

printf -- '--- sandboxed launch really invokes the engine ---\n'
"${CLI}" sandbox winapp --on >/dev/null 2>&1 || true
# With the stub, bwrap does not exec, so check the recorded command instead.
run_app winapp
if grep -qx -F "wine" "${ARGLOG}" 2>/dev/null; then
  ok_ "wine is placed inside the sandbox"
else
  no_ "wine is placed inside the sandbox"
fi

# --- rejection -------------------------------------------------------------
printf -- '--- rejection ---\n'
if "${CLI}" sandbox winapp --allow telepathy >/dev/null 2>&1; then
  no_ "unknown capability is rejected"
else
  ok_ "unknown capability is rejected"
fi

# --- audit -----------------------------------------------------------------
printf -- '--- audit ---\n'
AUDIT_OUT="$("${CLI}" audit winapp 2>/dev/null || true)"
AUDIT_FULL="$("${CLI}" audit 2>/dev/null || true)"
if grep -q -F "sandbox.change" <<<"${AUDIT_OUT}"; then
  ok_ "capability changes are audited"
else
  no_ "capability changes are audited"
fi
if grep -q -F "sandbox.run" <<<"${AUDIT_OUT}"; then
  ok_ "sandboxed launches are audited"
else
  no_ "sandboxed launches are audited"
fi
if grep -q -F "sandbox.bypass" <<<"${AUDIT_FULL}"; then
  ok_ "sandbox bypasses are audited"
else
  no_ "sandbox bypasses are audited"
fi

# --- summary ---------------------------------------------------------------
printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]] || exit 1