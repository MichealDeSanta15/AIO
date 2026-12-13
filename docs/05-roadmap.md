# 05 — Roadmap

Solo, unpaid, part-time. Timeboxes are deliberately pessimistic; the point of each
milestone is a **shippable artefact**, never a percentage.

---

## M0 — Proof of concept (weeks 1–2)

**Question it answers:** does a Linux base + Wine actually run a `.exe` on my hardware?

| Task | Deliverable |
|---|---|
| Repo scaffold | README, plan, docs, CI |
| archiso profile | `iso/` builds without error |
| `aio` CLI skeleton | `install`, `run`, `apps`, `doctor` |
| Wine engine | `engines/wine.sh` + baseline prefix |
| VM test | a `.exe` runs in QEMU |
| CI | shellcheck + `aio --help` smoke test |

**Exit criteria:** `./scripts/build-iso.sh` produces an ISO; booting it in QEMU and
double-clicking a test `.exe` opens the app.

---

## M1 — v0.1 installable (months 1–2)

**Question:** can a stranger install and use it?

- Branded ISO, Calamares installer, first-boot wizard
- Session choice at first boot: Full (Plasma) / Lite (Hyprland)
- `aio` v0.1 complete: install, run, apps, remove, doctor, sandbox
- File manager integration: `.exe` double-click → install flow
- Pacman repo skeleton for AIO packages (aio, darling, wine-aio)
- Boot on bare metal on at least 2 machines
- Public release: ISO + checksum + release notes

**Exit criteria:** a person who has never seen AIO can go from ISO to running
`notepad++.exe` in under 20 minutes.

---

## M2 — macOS stack (months 2–4)

- Darling built from source, packaged, reproducible build script
- `.dmg` mount → `.app` extraction → register → launch
- `.pkg` payload extraction + script shims
- Wayland window integration (window, clipboard, DnD)
- `aio install foo.dmg` / `aio run *.app`
- Compatibility prediction before install

**Exit criteria:** a `.dmg` downloads, installs, and the app opens in a window.

---

## M3 — One OS (months 4–6)

- Unified launcher with source badges (NATIVE / WINE / DARLING)
- Unified file manager: one tree, three roots, source icons per file
- One visual theme applied across Qt, GTK, Win32, and Cocotron windows
- Settings app fronting `aio`
- `aio apps` / `aio search` across all three

**Exit criteria:** a reviewer cannot tell from a screenshot where an app came from.

---

## M4 — Tight (months 6–9)

- Secure Boot with self-signed keys, signed UKI, dm-verity `/usr`
- bwrap sandbox on by default for every app
- Privacy gate + permissions UI + audit log
- Memory tuning: zram, oomd, `memory.high`, service trimming
- Benchmark harness in CI: boot time, idle RAM, launch latency
- Targets hit: ≤400 MB Lite idle, ≤1.0 GB Full idle

**Exit criteria:** memory and security numbers are published and reproducible.

---

## M5 — Dev soul (months 9–12)

- btrfs snapshots + rollback UI
- Declarative system config + `aio apply`
- Dev mode toggle (signing off, root shell, eBPF)
- `aio build` — one tree → ELF + PE + Mach-O
- SDK, docs, sample apps
- Community compatibility DB

**Exit criteria:** a developer prefers AIO to plain Arch for cross-platform work.

---

## v1.0 (months 12–18)

- Stable signed releases
- Updater with atomic rollback
- Community package repo
- Documentation site
- Compatibility DB with real user reports

---

## Post-1.0

| Item | Notes |
|---|---|
| ARM64 image | FEX for Windows, native Darling ARM64 |
| RISC-V experiment | low priority |
| FreeBSD personality | interesting, not planned |
| Android personality | Waydroid exists; possible engine adapter |
| Own compositor | only if Plasma and Hyprland both become blockers |

---

## Solo discipline rules

1. **No milestone longer than 2 months.** If it is, split it.
2. **Every milestone ends with something installable.**
3. **No new subsystem until the last one is measured.**
4. **Contribute upstream at least once per month** (Wine or Darling) so the relationship
   stays alive.
5. **Publish numbers, not vibes.** Boot time, RAM, app counts.
6. **When stuck for 3 days, cut scope, don't extend time.**
