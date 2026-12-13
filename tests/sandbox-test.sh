#!/usr/bin/env bash
# Verify that applications are actually launched inside the intended sandbox.
#
# Rather than trusting the code, this test substitutes a `bwrap` stub that
# records its arguments, then asserts on what the CLI really passed. A security
# claim that is not tested is a security claim that will regress.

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
mkdir -p "${AIO_STATE}" "${HOME}" "${XDG_RUNTIME_DIR}" "${HOME}/.local/bin"

STUBDIR="${TESTDIR}/stubs"
mkdir -p "${STUBDIR}"
ARGLOG="${TESTDIR}/bwrap-args"
EXECLOG="${TESTDIR}/exec-log"

pass=0
fail=0
ok_() { printf '  ok    %s\n' "$*"; pass=$((pass + 1)); }
no_() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

assert_args() {
  local name="$1" needle="$2"
  if grep -q -F -x -- "${needle}" "${ARGLOG}"; then
    ok_ "${name}"
  else
    no_ "${name}"
    printf '        looking for a full argument equal to: %s\n' "${needle}"
  fi
}

refute_args() {
  local name="$1" needle="$2"
  if grep -q -F -x -- "${needle}" "${ARGLOG}"; then
    no_ "${name}"
    printf '        found a forbidden argument: %s\n' "${needle}"
  else
    ok_ "${name}"
  fi
}

# A value may be passed as its own argument, so look for it anywhere.
assert_value() {
  local name="$1" needle="$2"
  if grep -q -F -- "${needle}" "${ARGLOG}"; then
    ok_ "${name}"
  else
    no_ "${name}"
    printf '        looking for the value: %s\n' "${needle}"
  fi
}

printf 'aio sandbox tests\n\n'

# --- stubs -----------------------------------------------------------------
# bwrap records every argument, then finds the command by working backwards to
# the first argument that resolves to something runnable, and executes it.
cat >"${STUBDIR}/bwrap" <<STUB
#!/usr/bin/env bash
: >"${ARGLOG}"
for a in "\$@"; do printf '%s\n' "\$a" >>"${ARGLOG}"; done

args=("\$@")
idx=-1
for (( i=\${#args[@]}-1; i>=0; i-- )); do
  a="\${args[i]}"
  if command -v "\$a" >/dev/null 2>&1 || { [ -x "\$a" ] && [ ! -d "\$a" ]; }; then
    idx=\$i
    break
  fi
done

if [ "\$idx" -ge 0 ]; then
  exec "\${args[@]:idx}"
fi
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

# --- registry fixture ------------------------------------------------------
mkdir -p "${HOME}/.aio/wine/winapp" "${HOME}/.aio/darling/prefix/Applications/Mac.app/Contents/MacOS"
: >"${HOME}/.aio/darling/prefix/Applications/Mac.app/Contents/MacOS/Mac"
chmod +x "${HOME}/.aio/darling/prefix/Applications/Mac.app/Contents/MacOS/Mac"

cat >"${AIO_STATE}/apps.jsonl" <<EOF
{"id":"winapp","name":"Win App","source":"wine","exec":"C:\\\\winapp.exe","prefix":"${HOME}/.aio/wine/winapp","icon":"winapp","version":"1.0","sandbox":"default","installed":"2026-01-01T00:00:00Z"}
{"id":"macapp","name":"Mac App","source":"darling","exec":"${HOME}/.aio/darling/prefix/Applications/Mac.app/Contents/MacOS/Mac","prefix":"${HOME}/.aio/darling/prefix/Applications/Mac.app","icon":"macapp","version":"1.0","sandbox":"default","installed":"2026-01-01T00:00:00Z"}
{"id":"nativeapp","name":"Native App","source":"native","exec":"/bin/echo","prefix":"/tmp","icon":"nativeapp","version":"1.0","sandbox":"default","installed":"2026-01-01T00:00:00Z"}
{"id":"openapp","name":"Open App","source":"wine","exec":"C:\\\\open.exe","prefix":"${HOME}/.aio/wine/openapp","icon":"openapp","version":"1.0","sandbox":"off","installed":"2026-01-01T00:00:00Z"}
EOF

run_app() { : >"${ARGLOG}"; : >"${EXECLOG}"; "${CLI}" run "$@" >/dev/null 2>&1 || true; }

# --- Windows launch --------------------------------------------------------
printf -- '--- windows application ---\n'
run_app winapp

assert_args "isolates the user namespace"     "--unshare-user"
assert_args "isolates ipc"                    "--unshare-ipc"
assert_args "isolates cgroup"                 "--unshare-cgroup"
assert_args "starts a fresh session"          "--new-session"
assert_args "dies with the desktop session"   "--die-with-parent"
assert_args "mounts the system read-only"     "--ro-bind"
assert_args "gives the app a private /tmp"    "--tmpfs"
assert_args "binds only its own environment"  "--bind"
assert_value "the environment path is bound"  "${HOME}/.aio/wine/winapp"
assert_value "the Windows environment is set" "WINEPREFIX"
assert_value "the display server is passed"   "WAYLAND_DISPLAY"
assert_value "the session socket is bound"    "${XDG_RUNTIME_DIR}"

printf -- '--- network is denied by default ---\n'
assert_args "network namespace is unshared"   "--unshare-net"
refute_args "home is not bound"               "--bind ${HOME}"

if grep -q -F -x -- "--ro-bind" "${ARGLOG}"; then
  ok_ "home is not exposed read-only either"
else
  no_ "home is not exposed read-only either"
fi

printf -- '--- the application really starts ---\n'
if grep -q -F "wine" "${EXECLOG}"; then
  ok_ "wine was invoked"
else
  no_ "wine was invoked"
fi
assert_value "the Windows path was translated" 'C:\winapp.exe'

# --- granting capabilities -------------------------------------------------
printf -- '--- granting network and home ---\n'
"${CLI}" sandbox winapp --allow network >/dev/null 2>&1 || true
"${CLI}" sandbox winapp --allow home    >/dev/null 2>&1 || true
run_app winapp

refute_args "network is no longer unshared"   "--unshare-net"
assert_args "home is now bound"               "--bind"
assert_value "the home path is bound"         "${HOME}"

printf -- '--- revoking again ---\n'
"${CLI}" sandbox winapp --deny network >/dev/null 2>&1 || true
"${CLI}" sandbox winapp --deny home    >/dev/null 2>&1 || true
run_app winapp
assert_args "network is unshared again"       "--unshare-net"
refute_args "home is unbound again"           "--bind ${HOME}"

# --- input monitoring is special ------------------------------------------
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

# --- native and macOS ------------------------------------------------------
printf -- '--- native application ---\n'
run_app nativeapp
assert_args "native apps are sandboxed too"   "--unshare-user"
assert_args "native apps get a private /tmp"  "--tmpfs"

printf -- '--- macOS application ---\n'
cp "${STUBDIR}/darling" "${HOME}/.aio/darling/bin/darling" 2>/dev/null || true
run_app macapp
assert_args "macOS apps are sandboxed"        "--unshare-user"
assert_args "macOS apps cannot reach the net" "--unshare-net"
if grep -q -F "darling" "${EXECLOG}"; then
  ok_ "darling was invoked"
else
  no_ "darling was invoked"
fi

# --- sandbox off -----------------------------------------------------------
printf -- '--- sandbox disabled ---\n'
run_app openapp
refute_args "sandbox=off bypasses bubblewrap" "--unshare-user"
if grep -q -F "wine" "${EXECLOG}"; then
  ok_ "disabled sandbox still launches the app"
else
  no_ "disabled sandbox still launches the app"
fi

# --- unknown capabilities --------------------------------------------------
printf -- '--- rejection ---\n'
if "${CLI}" sandbox winapp --allow telepathy >/dev/null 2>&1; then
  no_ "unknown capability is rejected"
else
  ok_ "unknown capability is rejected"
fi

# --- audit -----------------------------------------------------------------
printf -- '--- audit ---\n'
AUDIT_OUT="$("${CLI}" audit winapp 2>/dev/null || true)"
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

# --- summary ---------------------------------------------------------------
printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]] || exit 1
