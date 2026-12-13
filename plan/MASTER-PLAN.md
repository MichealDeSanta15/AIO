# AIO — Master Plan

**Owner:** Manmohit Singh
**Repo:** https://github.com/MichealDeSanta15/AIO
**Date opened:** 2026-12-13
**Last updated:** 2026-12-13

You are reading the top-level plan. Each numbered doc under `docs/` expands one section.

---

## 0. Mission

One operating system that runs Linux, Windows and macOS software from a single desktop,
with:

- **security as tight as macOS** — signed system, sandboxed by default, no ambient root
- **compatibility as broad as Windows** — "it just runs" for the common case
- **customisation and development like Linux** — everything scriptable, everything replaceable
- **memory discipline better than Windows** — usable on 4 GB, comfortable on 8 GB

for free, built and maintained by one person, in the open.

---

## 1. The four hard truths

These are the constraints every later decision obeys. Re-read them whenever a plan drifts.

### 1.1 Three ecosystems, three instruction sets — and that is a physical floor

| Ecosystem | Dominant ISA |
|---|---|
| Windows `.exe` | x86-64 (legacy x86, and ARM64 growing) |
| macOS `.app` | ARM64 (Apple Silicon, since 2020) |
| Linux | x86-64 / ARM64 / RISC-V |

A macOS ARM64 binary cannot execute on x86-64 hardware without instruction translation.
Apple itself ships Rosetta 2 to do exactly that; it *is* a layer. **"Native with no layer
across architectures" is not achievable by anyone.**

**What AIO commits to instead:**

- **Native** = the binary's ISA matches the host, so instructions execute directly.
  Only API calls cross a translation boundary — which is true of *every* OS.
- **Translated** = ISA mismatch, instruction-level translation used (Wine's WoW64,
  QEMU-user, FEX) with no full-machine virtualisation.

Ceiling: **100%** for matching ISA, **70–90% speed** for mismatched. We state this
honestly in the README and never advertise otherwise.

### 1.2 Closed frameworks cannot be reimplemented completely

Cocoa/AppKit is closed source. Wine reimplemented Win32 from the outside over 31 years
and reached ~95%. Darling, doing the same for macOS, is at 30–50% on GUI apps and
climbing fast (Steam, VLC, Xcode, Cuphead all run as of late 2026).

**Consequence:** macOS GUI fidelity is the *last* thing that will be good, and AIO's
job is to fuse Darling's momentum with a decent UI, not to solve it alone.

### 1.3 The kernel is not the project

Linux is ~30M lines and works on every piece of hardware. Writing one is a 10–15 year,
300-engineer effort. AIO inherits it.

**AIO's product surface is:** the ISO, the integration layer, the `aio` CLI, the shell
configuration, the hardening, and the measurement suite. Everything else is reused.

### 1.4 One person

Solo, unpaid, volunteer. That dictates:

- integrate, do not fork (forks rot in ~3 months solo)
- no kernel work, no compositor work, no filesystem work
- one repo, one ISO, one CLI until v1.0
- every milestone must produce something installable and testable

---

## 2. Architecture

```
┌──────────────────────────────────────────────────────────────┐
│  UNIFIED SHELL  Plasma 6 "Full"  +  Hyprland "Lite"           │
│  one theme · one launcher · one file manager · one settings  │
├──────────────────┬───────────────────┬───────────────────────┤
│  LINUX           │  WINDOWS          │  macOS                │
│  ELF · glibc     │  PE · WoW64       │  Mach-O · dyld        │
│  native syscalls │  Wine 11+         │  Darling              │
│                  │  wineserver IPC   │  darlingserver IPC    │
├──────────────────┴───────────────────┴───────────────────────┤
│  SHARED FOUNDATION                                           │
│  one kernel · one scheduler · one page cache · one driver    │
│  stack · one security model · one filesystem tree            │
├──────────────────────────────────────────────────────────────┤
│  Arch Linux base · btrfs · systemd · Wayland                 │
├──────────────────────────────────────────────────────────────┤
│  x86-64 hardware (v1)                                        │
└──────────────────────────────────────────────────────────────┘
```

**Why this shape works** — it is the Windows NT subsystem model and the WSL1 model.
WSL1 implemented the entire Linux syscall surface as a Windows personality and ran
unmodified Linux binaries at 98–99% of native. Same principle: *personality servers
above a shared kernel*.

### 2.1 Stack choices and why

| Component | Choice | Reason |
|---|---|---|
| Base | Arch Linux + archiso | newest kernel/Wine/Darling, ISO reproducible in minutes, one maintainer can keep it current |
| Init | systemd | already there, `systemd-oomd`, `systemd-repart`, `systemd-homed` we need |
| Filesystem | btrfs | snapshots, compression, subvolumes for atomic rollback |
| Display | Wayland | Plasma 6 mature; XWayland only for legacy |
| Desktop (Full) | KDE Plasma 6 | themeable to mimic mac *and* windows, tiling available |
| Desktop (Lite) | Hyprland | ≤400 MB idle, the actual low-RAM story |
| Windows | Wine 11+ | WoW64 complete: 32-bit and 16-bit without 32-bit libs |
| macOS | Darling | only implementation that exists; improved massively through 2026 |
| Installer | Calamares | well understood, brandable |
| Packaging | pacman + AUR + own repo | zero reinvention |

---

## 3. Compatibility strategy

Detailed in [`docs/04-compatibility.md`](docs/04-compatibility.md).

### 3.1 Windows

- **Engine:** Wine 11 (Jan 2026, WoW64 fully supported, `ntsync`).
- **Graphics:** DXVK (D3D9/10/11 → Vulkan), VKD3D-Proton (D3D12), Wine-Wayland driver.
- **Per-app prefixes:** one Wine prefix per application, not one shared `~/.wine`. Isolation
  by default. Managed entirely by `aio`.
- **Install path:** `.exe` / `.msi` double-click → `aio install` → prefix created, DLL
  overrides applied, entry registered.
- **Ceiling:** 85–95% apps; anti-cheat titles excluded by design (kernel drivers).

### 3.2 macOS

- **Engine:** Darling, built from source, packaged as a pacman package.
- **Formats:** `.dmg` (UDIF/HFS+/APFS image → mount read-only → extract `.app`),
  `.pkg` (xar → payload → scripts), raw `.app` bundles.
- **Shell:** Cocotron/AppKit → Wayland surface. One window manager for all three stacks.
- **Prefix:** `~/.darling`, managed by `aio`.
- **Ceiling:** CLI 80–90%; GUI 30–50% and climbing as upstream improves.

### 3.3 Linux

- Native, zero interruption. Native packages preferred in the launcher so users don't
  accidentally route a Linux app through a compatibility layer.

### 3.4 Unified application model

One registry (`/var/lib/aio/apps.json`) describes every installed app regardless of source:

```json
{
  "id": "steam",
  "name": "Steam",
  "source": "wine",
  "exec": "aio-run steam",
  "sandbox": { "network": true, "home": ["~/.local/share/Steam"] },
  "icon": "steam"
}
```

The launcher, file manager, settings and `aio apps` all read this one file.

---

## 4. Security

Detailed in [`docs/03-security.md`](docs/03-security.md).

Target: macOS-grade, *minus* macOS' opacity.

1. **Chain of trust:** UEFI Secure Boot (`sbctl` self-signed) → signed UKI → dm-verity
   immutable `/usr`. System volume cannot be mutated without breaking the hash.
2. **No ambient root.** `root` login disabled; `doas` for the human, capabilities for
   services, polkit prompts for privilege escalation.
3. **Sandbox everything by default.** `bubblewrap` wrapper on every `.exe`, `.app` and
   Flatpak. Wine prefixes see only their own `C:\`; macOS apps see only their prefix.
4. **Explicit file grants.** Security-scoped-bookmark model: an app sees only what the
   user clicked on, not the whole home directory.
5. **Privacy gate (TCC equivalent).** Camera, microphone, screen capture, location,
   input monitoring — per app, per prompt, revocable, audited.
6. **Plain-language permissions UI.** The macOS feature we fix: every app gets a readable
   permissions page. No opaque `entitlements.plist`.
7. **Hardening:** full ASLR, W^X, CET shadow stack (x86-64), kernel lockdown, AppArmor
   profiles, default-deny inbound `nftables`, no unprivileged `ptrace`.
8. **Audit:** append-only local log of every privilege grant and sandbox denial.

---

## 5. Memory

Detailed in [`docs/06-memory.md`](docs/06-memory.md).

| Target | Value |
|---|---|
| Idle, Lite session | **≤ 400 MB** |
| Idle, Full session | **≤ 1.0 GB** |
| Idle + 5 background apps | **≤ 1.5 GB** |
| Usable | 4 GB |
| Comfortable | 8 GB |

Mechanisms (all existing, all configuration):

- `zram` with zstd — compressed swap in RAM, no disk thrash
- `systemd-oomd` driven by PSI — reclaim *before* OOM, no stutter
- `memory.high` per app scope — soft limits, a runaway `.exe` cannot starve a compile
- btrfs `zstd` compression — smaller page cache pressure, longer SSD life
- aggressive service trimming — every disabled unit is RAM returned to the user
- shared-library deduplication across the three runtimes

Enforced in CI by a **memory-pressure harness** that allocates until OOM and asserts no
app is killed before it was warned.

---

## 6. Customisation and development

Detailed in [`docs/07-devtools.md`](docs/07-devtools.md).

- **Declarative system config** — versioned files, `aio apply` converges, rollback is a
  git checkout. Friendly UI for non-developers.
- **Atomic A/B-style updates** via btrfs snapshots — update in the background, switch on
  reboot, instant rollback. No "configuring 47%".
- **Everything scriptable** — shell, compositor, keybinds, theme, all text, all hot-reload.
- **Dev mode** — one toggle: disable signing, root shell, live kernel patching, eBPF.
  Clearly marked, clearly reversible.
- **`aio build`** — one tree builds ELF, PE and Mach-O. Test all three ecosystems on one
  machine. This is the feature nobody else has.

---

## 7. Milestones

### M0 — Proof (1–2 weeks) 🔄
**Done when:** a VM boots Arch + Plasma + Wine, and a real `.exe` opens and runs.

- [x] repo scaffolded
- [x] archiso profile that validates, with staged content
- [x] ISO builds in CI (verification in progress)
- [x] Wine 11 engine preparation, DXVK/VKD3D staging, ntsync detection
- [ ] one `.exe` runs in the VM
- [ ] CI green

**Progress notes.** The CLI, sandbox, registry, triple-target build, compatibility
database and desktop integration are built and tested (44 local checks across six
suites). The ISO now assembles in CI. The remaining M0 step is booting it and
running a real Windows binary.

### M1 — v0.1 ISO (month 1–2)
**Done when:** a stranger can download, install and run a `.exe`.

- [ ] branded ISO + Calamares installer
- [ ] first-boot wizard (user, theme, session choice)
- [ ] `aio` CLI v0.1: install/run/apps/doctor
- [ ] `.exe` double-click works from the file manager
- [ ] boots on real hardware
- [ ] published release

### M2 — macOS stack (month 2–4)
**Done when:** double-clicking a `.dmg` installs and launches the app.

- [ ] Darling packaged and shipped
- [ ] `.dmg` mount + `.app` extraction
- [ ] `.pkg` payload extraction
- [ ] Wayland window integration
- [ ] `aio run *.app`

### M3 — One OS (month 4–6)
**Done when:** it stops feeling like three things bolted together.

- [ ] unified launcher with NATIVE/WINE/DARLING badges
- [ ] unified file manager (one tree, three prefixes)
- [ ] one visual theme across Win32/GTK/Qt/Cocotron windows
- [ ] settings app
- [ ] `aio install` for all three formats

### M4 — Tight (month 6–9)
**Done when:** security and memory targets are measured and met.

- [ ] Secure Boot + UKI + dm-verity
- [ ] bubblewrap sandbox default-on
- [ ] privacy gate + permissions UI
- [ ] memory benchmarks hit targets
- [ ] CI regression gates

### M5 — Dev soul (month 9–12)
**Done when:** a developer prefers it to plain Arch.

- [ ] snapshots + rollback UI
- [ ] declarative config + `aio apply`
- [ ] dev mode
- [ ] `aio build` triple-target
- [ ] SDK + docs

### v1.0 (12–18 months)
Stable, documented, signed releases; community repo; AppDB-style compatibility tracker.

---

## 8. Risks and mitigations

| Risk | Likelihood | Mitigation |
|---|---|---|
| Darling packaging is hard | high | build once, cache artefact; fall back to container fallback at M2 if needed |
| Darling CI exceeds free build limits (WebKit > 6 h) | certain | self-hosted runner or prebuilt binary repo; document it |
| Solo burnout | high | every milestone ships something; no milestone longer than 2 months |
| Scope creep into kernel/compositor | high | design rules §1.3, enforced at review |
| Wine regression breaks apps | medium | pin Wine version in the repo, test suite before bumping |
| Legal (Apple/MS binaries) | low if disciplined | clean-room only, never redistribute vendor code |
| Upstream Darling fork diverges | medium | contribute upstream, never maintain a private fork |

---

## 9. Legal

- Never ship Apple or Microsoft binaries or frameworks. Interoperability
  reimplementation is defensible (Sega v. Accolade); redistribution is not.
- Wine is LGPL, Darling is GPL/LGPL — fine to ship and link, publish modifications.
- Linux is GPL-2.0 — publish kernel modifications. AIO is GPL-3.0-or-later.
- No trademark use: never "Mac", "macOS", "Windows" in the product name or branding.
  Descriptive compatibility statements are fine.
- DMCA §1201 remains a theoretical risk for DRM circumvention; Wine has lived with it.

---

## 10. Decisions log

| # | Decision | Why | Date |
|---|---|---|---|
| D1 | Linux basis, not microkernel | solo, 10-year gap | 2026-12-13 |
| D2 | x86-64 only for v1 | native Wine + native Darling; ARM adds two translators | 2026-12-13 |
| D3 | Arch + archiso | newest packages, reproducible ISO, AUR | 2026-12-13 |
| D4 | Wine + Darling + native, no VMs | no full-machine virtualisation per requirement | 2026-12-13 |
| D5 | Per-app prefixes | isolation by default | 2026-12-13 |
| D6 | Plasma 6 Full + Hyprland Lite | coverage + the low-RAM story | 2026-12-13 |
| D7 | One CLI is the product | unification lives there, not in the kernel | 2026-12-13 |
| D8 | Contribute upstream, never fork | solo maintainability | 2026-12-13 |
| D9 | zig as the preferred cross-toolchain | one binary emits ELF, PE and Mach-O; no SDK mountain | 2026-12-13 |
| D10 | Per-app capability files, not registry fields | capabilities change far more often than installs; hand-editable | 2026-12-13 |
| D11 | `AIO_NO_JQ` escape hatch | the fallback parser must be testable deterministically | 2026-12-13 |
| D12 | Ship without an installer until the repo exists | Calamares is AUR-only; a bootable desktop first | 2026-12-13 |
| D13 | ASCII-only scripts | legacy console code pages corrupt output and comparisons | 2026-12-13 |
