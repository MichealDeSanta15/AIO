# What is actually verified

A project like this attracts confident claims. This file exists so that every
statement about AIO can be checked, and so that anything not yet proven is
listed as unproven rather than implied.

Last updated: 2026-12-13

---

## Verified, with the check that proves it

| Claim | Proof | Runs |
|---|---|---|
| The CLI runs, parses arguments, and rejects bad input | `tests/cli-test.sh` (37 checks) | every push |
| Installing a macOS bundle works end to end | `tests/integration-test.sh` (21 checks) | every push |
| Applications are actually sandboxed as documented | `tests/sandbox-test.sh` (37 checks) | every push |
| The registry behaves identically with and without jq | `tests/registry-test.sh` (16 checks) | every push |
| One source tree produces ELF, PE and Mach-O | `tests/build-test.sh` (6 checks, by magic bytes) | every push |
| `.exe`/`.dmg`/`.pkg` get an "Install with AIO" action | `tests/desktop-test.sh` (20 checks) | every push |
| The archiso profile is structurally valid | `scripts/validate-profile.sh` | every push |
| Every package in the image exists in the repos | `scripts/check-package-names.sh` (103 names) | every push |
| Scripts are portable to GNU userland | `scripts/lint-hazards.sh` | every push |
| Scripts are free of common shell errors | `shellcheck -x` | every push |
| Scripts are executable in the git index | `scripts/fix-exec-bits.sh --check` | every push |
| Every referenced document exists | CI docs job | every push |
| The ISO assembles | CI `Build ISO` job | every push to main |

Run everything locally with:

```bash
./scripts/dev-check.sh
```

---

## Verified once, by hand, and recorded here

| Claim | Evidence |
|---|---|
| `aio build --all` emits three real formats | One `hello.c` produced `7f454c46` (ELF), `4d5a` (PE), `cffaedfe` (Mach-O). The test asserts the same bytes on every run. |
| The sandbox isolates the network | The `bwrap` stub records `--unshare-net` unless `network` was granted; asserted in the suite. |
| The home directory is not visible to an app | The stub records no bind whose target is `$HOME`; asserted in the suite. |
| Installing a `.app` registers a launchable app | Synthetic bundle fixture, `tests/integration-test.sh`. |

---

## Not yet verified

Be sceptical of these until they appear above.

| Claim | Status |
|---|---|
| The ISO boots on real hardware | **unverified.** It builds; nobody has booted it in this repository yet. |
| A real Windows `.exe` runs under AIO | **unverified.** The engine preparation exists; the run has not happened. |
| A real macOS `.app` runs | **unverified.** Darling is not packaged yet. |
| Idle memory targets (400 MB / 1.0 GB) | **unverified.** The measurement scripts exist; the numbers do not. |
| Boot time under 15 seconds | **unverified.** |
| Secure Boot, dm-verity, signed images | **not implemented.** Documented as M4. |
| Declarative config and rollback | **partially implemented.** Snapshot commands exist; the declarative layer does not. |
| Runtime overhead figures in `docs/01-architecture.md` | **estimates**, taken from Wine, Proton and Darling reports, not measured on AIO. |

---

## Claims that will never be verifiable

These are physical or legal limits, stated so nobody expects them later.

| Claim | Why not |
|---|---|
| "All software runs natively with no translation layer" | Cross-architecture execution requires instruction translation. No OS does otherwise, including macOS (Rosetta 2). |
| "macOS GUI apps run perfectly" | AppKit is closed source. Reimplementation is partial by nature. |
| "Anti-cheat games work" | They require a Windows kernel driver, which is a rootkit by design. |
| "100% Windows compatibility" | Wine has 31 years and is at 85-95%. |

---

## How to keep this honest

1. When something is claimed in `README.md` or `docs/`, add a row above with the
   check that proves it.
2. When a check is deleted, delete the claim in the same commit.
3. Never move a row from "not yet verified" to "verified" without the command
   that produces the evidence.