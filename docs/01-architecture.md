# 01 — Architecture

## Overview

AIO is a Linux distribution with three **application personality** stacks running above
one shared kernel. The design is deliberately derivative: it mirrors the Windows NT
subsystem model (POSIX and OS/2 personalities above the NT executive) and WSL1 (the entire
Linux syscall surface as a Windows personality, running unmodified Linux binaries at
98–99% of native speed).

The bet is simple: **the pieces that are hard already exist and are improving fast; the
pieces that are missing are integration and product.**

```
┌─────────────────────────────────────────────────────────────────┐
│  PRODUCT LAYER                                                  │
│  aio CLI · unified launcher · unified file manager · settings    │
│  one theme · one permissions UI · one update mechanism           │
├─────────────────────────────────────────────────────────────────┤
│  PERSONALITY LAYER                                              │
│  ┌──────────────┐  ┌──────────────┐  ┌───────────────────────┐  │
│  │ LINUX        │  │ WINDOWS      │  │ macOS                 │  │
│  │ ELF / glibc  │  │ PE / WoW64   │  │ Mach-O / dyld         │  │
│  │ native       │  │ Wine 11+     │  │ Darling               │  │
│  │ syscalls     │  │ wineserver   │  │ darlingserver         │  │
│  └──────────────┘  └──────────────┘  └───────────────────────┘  │
├─────────────────────────────────────────────────────────────────┤
│  SHARED FOUNDATION                                              │
│  Linux kernel · EEVDF scheduler · unified page cache             │
│  DRM/KMS drivers · PipeWire · Wayland · btrfs · systemd          │
├─────────────────────────────────────────────────────────────────┤
│  HARDWARE                                                       │
│  x86-64 v1 (ARM64 in the v2 image)                              │
└─────────────────────────────────────────────────────────────────┘
```

## Why not one kernel with three binary loaders

Three reasons, in order of importance:

1. **The API surfaces are the work, not the loader.** Wine is 4M+ lines because Win32
   is enormous, not because parsing PE is hard. Writing a PE loader takes a weekend;
   being compatible with 30 years of Windows quirks takes decades. Darling is the same
   story for Mach-O/Cocoa. Those man-years already exist in projects we can reuse.

2. **Personality servers can fail independently.** If Darling crashes, the Linux
   session and the Windows session keep running. In a single-kernel design a bug in a
   macOS personality can take the machine down.

3. **Solo maintainability.** You inherit Wine's and Darling's upstream work. You do not
   inherit it if you reimplement them.

## The shared foundation — what actually gets shared

This is the real value of AIO over "install three VMs":

| Resource | Shared? | Effect |
|---|---|---|
| Kernel & scheduler | yes | Windows apps get EEVDF latency, not Windows' scheduler |
| Page cache | yes | one copy of every file page across all three stacks |
| GPU drivers | yes | one Mesa/DRM stack serves `.exe`, `.app`, and native |
| Audio (PipeWire) | yes | one mixer for all three |
| Clipboard / drag-drop | yes | bridged explicitly (see `docs/04`) |
| Firewall / nftables | yes | one policy for one network namespace |
| Security policy | yes | the same sandbox applies to `.exe` as to ELF |
| Memory accounting | yes | one systemd-oomd sees all three |

What is **not** shared: filesystem namespaces (each prefix is a separate root), which is
intentional and is the isolation boundary.

## Boot chain

```
UEFI firmware
  └─ Secure Boot (self-signed keys via sbctl)
      └─ systemd-boot / UKI (signed unified kernel image)
          └─ initramfs: dm-verity root hash from signed cmdline
              └─ /usr read-only (immutable, hash-verified)
                  ├─ /etc, /var  writable (overlay for /etc)
                  ├─ systemd → Plasma 6 or Hyprland
                  └─ aio-daemon → app registry → launcher
```

## Runtime layout

| Path | Purpose | Writable |
|---|---|---|
| `/usr` | OS + packages | no (dm-verity) |
| `/etc` | config | overlay, resets on update |
| `/var` | mutable state | yes |
| `/var/lib/aio/` | app registry, prefixes index | yes |
| `/home/<user>/.aio/wine/<app>/` | per-app Wine prefix | yes |
| `/home/<user>/.aio/darling/` | Darling prefix | yes |
| `/home/<user>/.local/share/aio/` | per-user app overrides | yes |

## Process model

- **`aio-daemon`** — user-scoped helper that owns the app registry and launches
  sandboxed processes. The CLI is a thin client to it; the GUI is another client.
- **`wineserver`** — one per Wine prefix, managed by `aio-daemon`.
- **`darlingserver`** — one per Darling prefix (multithreaded as of late 2026).
- **`bubblewrap`** — the process every app actually runs inside.

## Performance model

| Path | Cost |
|---|---|
| Native Linux app | zero overhead |
| Windows app (x86-64 host) | a few % — Wine's syscall shim + wineserver IPC |
| Windows app (cross-ISA) | 15–30% — instruction translation |
| macOS app (x86-64 binary on x86-64 host) | 5–15% — Mach IPC to darlingserver dominates |
| macOS app (ARM64 binary on x86-64 host) | 20–40% — translation + IPC |

Mach IPC is the known Darling bottleneck; upstream landed a multithreaded darlingserver
to address it. AIO's contribution is measurement and reporting, not a rewrite.

## Extensibility

- New personality = new engine adapter (`engines/<name>.sh`) + registry entry.
  A future `amiga` or `android` engine is additive, not a core change.
- Everything above the personality layer talks **only** to the app registry and the
  `aio` CLI. There is one integration seam, by design.
