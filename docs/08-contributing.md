# 08 — Contributing and maintaining

AIO is built by one person, in the open, for free. This document is the contract with
future-you (and any future contributor).

---

## Contribution policy

1. **Upstream first.** If a fix belongs in Wine or Darling, send it there. AIO carries
   the minimum possible patchset.
2. **Never fork upstream.** A private fork rots in weeks at solo scale. Track releases,
   pin versions, test before bumping.
3. **One integration seam.** Everything product-facing talks to the app registry and the
   `aio` CLI. New features that bypass that seam are rejected.
4. **No vendor binaries.** No Apple or Microsoft code, ever. Clean-room reimplementation
   or nothing.
5. **Every claim has a number.** Memory, boot, latency — measured in CI or not stated.

---

## Commit convention

```
area: short imperative summary

Longer explanation if needed. Why, not what.
```

Areas: `cli`, `iso`, `docs`, `configs`, `scripts`, `wine`, `darling`, `security`,
`memory`, `ci`, `plan`.

Examples:

```
cli: add aio sandbox --deny-network
iso: enable btrfs zstd compression in aiorepo
docs: document the macOS GUI ceiling honestly
```

---

## Branching

- `main` is always buildable.
- Work happens in short-lived branches; merge within days.
- Releases are tags: `v0.1.0`, `v0.2.0`, …
- No long-lived feature branches. They are how solo projects die.

---

## Testing

| Layer | Test | Runs |
|---|---|---|
| Shell | `shellcheck` | every push |
| CLI | `tests/cli.bats` style smoke tests | every push |
| ISO | build in CI, boot in QEMU, check login prompt | every push to `main` |
| Memory | 4 GB VM, idle + OOM harness | nightly |
| Compatibility | `.exe` / `.app` smoke set | nightly |
| Security | sandbox escape attempt suite | nightly |

---

## Release checklist

- [ ] `main` green
- [ ] ISO builds and boots on bare metal (at least one machine)
- [ ] `aio doctor` self-test passes
- [ ] memory targets met and recorded
- [ ] CHANGELOG updated
- [ ] checksums and signature published
- [ ] compatibility DB refreshed
- [ ] release notes written in plain language

---

## Maintenance calendar (solo reality)

| Cadence | Task |
|---|---|
| Daily | CI green, triage issues |
| Weekly | upstream Wine/Darling check, bump pins if tests pass |
| Monthly | one upstream contribution, compatibility DB update |
| Quarterly | release, memory benchmark refresh, risk review |
| Yearly | re-read the master plan; delete whatever stopped being true |

---

## When the project stalls

The plan anticipates this. Rules:

1. **Cut scope, never extend the deadline.** A smaller M3 shipped beats a perfect M3
   unshipped.
2. **Ship whatever works.** A beta with three known bugs is more valuable than silence.
3. **Write down why you stopped.** Future-you needs the context.
4. **The plan file is the source of truth**, not memory.

---

## Bus factor

One. That is the honest risk of the project.

Mitigations:

- everything reproducible from this repo
- no secrets in git, keys backed up separately
- every design decision recorded in `plan/MASTER-PLAN.md` §10
- no bespoke private tooling that only you understand

If AIO is ever handed over, it should be possible to build the ISO from a clean clone and
the docs in this repo alone. That is the test.
