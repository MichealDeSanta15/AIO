#!/usr/bin/env bash
# Integration test: exercise the real install paths using fixtures.
#
# Creates a synthetic .app bundle, a synthetic per-app macOS prefix and a
# stub engine, then walks install -> registry -> doctor -> remove.
#
# No root, no system changes.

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
mkdir -p "${AIO_STATE}" "${HOME}"

pass=0
fail=0

step() { printf '\n== %s\n' "$*"; }
ok_()  { printf '  ok    %s\n' "$*"; pass=$((pass + 1)); }
no_()  { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

check() {
  local name="$1" expected="$2"; shift 2
  local out
  out="$("$@" 2>&1 || true)"
  if grep -q -F -- "${expected}" <<<"${out}"; then
    ok_ "${name}"
  else
    no_ "${name}"
    printf '        expected: %s\n' "${expected}"
    printf '        output:   %s\n' "${out}"
  fi
}

# --- stubs -----------------------------------------------------------------
# A fake darling engine so the bundle paths are reachable without a real build.
mkdir -p "${HOME}/.aio/darling/bin" "${HOME}/.aio/darling/prefix"
cat >"${HOME}/.aio/darling/bin/darling" <<'STUB'
#!/bin/sh
echo "darling-stub: $*"
STUB
chmod +x "${HOME}/.aio/darling/bin/darling"
export PATH="${HOME}/.aio/darling/bin:${PATH}"

# --- fixtures --------------------------------------------------------------
step "creating a synthetic macOS application bundle"
APP="${TESTDIR}/TestApp.app"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cat >"${APP}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.test.TestApp</string>
<key>CFBundleName</key><string>Test App</string>
<key>CFBundleExecutable</key><string>TestApp</string>
<key>LSMinimumSystemVersion</key><string>10.13</string>
</dict></plist>
PLIST
cat >"${APP}/Contents/MacOS/TestApp" <<'BIN'
#!/bin/sh
echo "TestApp running"
BIN
chmod +x "${APP}/Contents/MacOS/TestApp"
ok_ "bundle created"

# --- install ---------------------------------------------------------------
step "installing the bundle"
check "install reports success"     "Installed Test App" "${CLI}" install "${APP}"
check "bundle copied into prefix"   "TestApp"            ls "${HOME}/.aio/darling/prefix/Applications/TestApp.app/Contents/MacOS"

step "registry after install"
check "app appears in the list"     "Test App"  "${CLI}" apps
check "app is tagged DARLING"       "DARLING"   "${CLI}" apps
check "app is findable by name"     "Test App"  "${CLI}" apps test

step "doctor explains the app"
check "doctor shows the source"     "DARLING"          "${CLI}" doctor testapp
check "doctor shows the bundle exe" "TestApp"          "${CLI}" doctor testapp
check "doctor reads the plist"      "Requires macOS"   "${CLI}" doctor testapp

step "permissions and audit"
check "permissions page renders"    "macOS environment" "${CLI}" perms testapp
check "audit recorded the install"  "app.install"       "${CLI}" audit testapp

step "sandbox controls"
check "sandbox lists capabilities"  "network"  "${CLI}" sandbox testapp
check "network can be granted"      "Granted"  "${CLI}" sandbox testapp --allow network
check "grant is reflected"          "allowed"  "${CLI}" sandbox testapp
check "sandbox can be disabled"     "DISABLED" "${CLI}" sandbox testapp --off
check "sandbox can be re-enabled"   "enabled"  "${CLI}" sandbox testapp --on

step "removal"
AIO_ASSUME_YES=1 "${CLI}" remove testapp >/dev/null 2>&1 || true
check "app is gone from the list"   "No applications registered" "${CLI}" apps

# --- native binary ---------------------------------------------------------
step "installing a native binary"
BIN="${TESTDIR}/mytool"
printf '#!/bin/sh\necho mytool\n' >"${BIN}"
chmod +x "${BIN}"
check "native binary installs"   "Installed mytool" "${CLI}" install "${BIN}"
check "native binary is tagged"  "NATIVE"           "${CLI}" apps
check "native binary is runnable" "mytool"          "${CLI}" run mytool

# --- rejection paths -------------------------------------------------------
step "rejects what it cannot handle"
cat >"${TESTDIR}/weird.xyz" <<'EOF'
not a program
EOF
check "unknown extension rejected" "unsupported file type" "${CLI}" install "${TESTDIR}/weird.xyz"

# --- summary ---------------------------------------------------------------
printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
[[ "${fail}" -eq 0 ]] || exit 1
