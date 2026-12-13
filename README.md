# AIO — All-In-One OS

> One system. Three ecosystems. Native where it can be, translated only where it must be.

AIO is a Linux-based operating system that runs **Linux**, **Windows (`.exe`)** and
**macOS (`.app` / `.dmg` / `.pkg`)** software from a single desktop — with macOS-grade
security, Windows-grade compatibility, and Linux-grade customisation.

AIO does not reimplement three operating systems. It **integrates three proven
compatibility stacks into one coherent product**, and spends its own effort on the
parts nobody else has built: the unified shell, one command surface, real hardening,
and genuine memory discipline.

---

## Status

| Milestone | State |
|---|---|
| M0 — Proof of concept (VM boots, runs a `.exe`) | 🚧 in progress |
| M1 — v0.1 installable ISO | ⬜ |
| M2 — macOS stack (`.dmg` → `.app` → window) | ⬜ |
| M3 — One OS (unified CLI + launcher + file manager) | ⬜ |
| M4 — Hardening + memory targets | ⬜ |
| M5 — Developer experience + snapshots | ⬜ |
| v1.0 | ⬜ |

What is already built and verified in this repository:

- the `aio` command, with 37 CLI checks, 21 integration checks, 37 sandbox
  checks, 16 registry checks and 20 desktop checks passing
- one application registry, tagged `NATIVE` / `WINE` / `DARLING`
- an enforced sandbox: network and home directory denied by default, input
  monitoring not grantable outside developer mode
- an audit log for installs, launches, capability changes and bypasses
- a complete archiso profile that validates, plus staging so the image matches
  the tree; the ISO assembles in CI
- `aio build --all`, producing ELF, PE and Mach-O from one source tree
- `aio compat`, a compatibility database that answers before you install
- double-click install for `.exe`, `.dmg`, `.pkg` and AppImage
- `shellcheck` clean, plus a portability lint that catches GNU-only traps

Exact evidence, and what is **not** yet verified, is in
[`docs/VERIFIED.md`](docs/VERIFIED.md). Read that before believing anything.

See [`docs/05-roadmap.md`](docs/05-roadmap.md), [`docs/BUILDING.md`](docs/BUILDING.md)
and [`plan/MASTER-PLAN.md`](plan/MASTER-PLAN.md).

---

## The three stacks

| Ecosystem | Binary format | Engine | Native? |
|---|---|---|---|
| Linux | ELF | the kernel | ✅ native |
| Windows | PE (`.exe`, `.dll`) | Wine 11+ | instruction-native, API translated |
| macOS | Mach-O (`.app`), UDIF (`.dmg`), xar (`.pkg`) | Darling | instruction-native (x86-64), API translated |

All three share **one kernel, one scheduler, one page cache, one driver stack, one
security model**. That sharing is the entire reason to build AIO instead of running
three VMs.

### Honest compatibility ceiling

| Target | Realistic |
|---|---|
| Native Linux (ELF) | 100% |
| Windows CLI + games | 85–95% |
| Windows GUI apps | 80–90% |
| Windows anti-cheat titles | 40–60% |
| macOS CLI | 80–90% |
| macOS GUI | 30–50%, climbing |
| `.dmg` / `.pkg` install | ~95% |

No layer-free cross-architecture execution exists. AIO translates **instructions**
only when the host ISA differs, and translates **APIs** always — as every OS does.

---

## Quick start

### In a VM (recommended first)

```bash
./scripts/bootstrap-dev.sh     # check host prerequisites
./scripts/build-iso.sh         # build out/aio-*.iso
./scripts/vm-test.sh           # boot it in QEMU
```

### On an existing Arch system (fastest path to testing the CLI)

```bash
sudo ./scripts/install-cli.sh
aio doctor
aio install ./some-setup.exe
```

---

## The `aio` command

Everything is a frontend to one CLI. This is the product.

```text
aio install <pkg>            native package from the repos
aio install <file.exe>       register with the Windows engine
aio install <file.dmg>       mount, extract .app, register with the macOS engine
aio install <file.pkg>       unpack payload, register with the macOS engine
aio install <file.AppImage>  register a native portable app

aio run <file|name>          launch anything by extension or registered name
aio apps                     unified list, tagged NATIVE / WINE / DARLING
aio remove <name>

aio compat [query]           what is known to work, and how well
aio compat --stats           summary of the compatibility database
aio compat --broken          everything known not to work, and why

aio build --all              one source tree -> ELF + PE + Mach-O
aio build --list             which toolchains this machine has

aio sandbox <name> [opts]    per-app jail (network, files, display)
aio perms <name>             plain-language permissions page
aio audit [name]             what actually happened, from the audit log
aio doctor [name]            why did it not launch?

aio memory                   live memory report, per app
aio snapshot [label]         btrfs snapshot of the system
aio rollback [label]
aio dev <on|off|status>      developer mode
aio session <full|lite>      switch desktop session
```

### `aio build` -- one tree, three ecosystems

The one feature nothing else has. Verified on a single machine, from one `hello.c`:

| Output | Format | Magic bytes |
|---|---|---|
| `build/elf/hello` | ELF | `7f454c46` |
| `build/pe/hello.exe` | PE | `4d5a` |
| `build/macho/hello` | Mach-O | `cffaedfe` |

`zig` covers all three targets from one binary, so no SDK mountain is required.
See [`docs/07-devtools.md`](docs/07-devtools.md).

---

## Repository layout

```
.
├── cli/                the `aio` command (bash, zero dependencies beyond coreutils)
│   ├── aio             entry point
│   └── lib/            subcommands
├── configs/            shipped configuration (systemd, plasma, sysctl, nftables)
├── docs/               architecture, security, memory, compatibility, roadmap
│                       plus VERIFIED.md: what is proven and what is not
├── iso/                archiso profile — this is what becomes the ISO
├── plan/               the master plan
├── scripts/            dev + build + test + benchmark helpers
└── .github/workflows/  CI: lint, shellcheck, ISO build, memory regression
```

---

## Design rules (non-negotiable)

1. **Never write a kernel, compositor or filesystem.** Inherit Linux, Plasma, btrfs.
2. **Integrate, don't fork.** Contribute upstream to Wine and Darling.
3. **One ISO, one repo, one CLI** until v1.0.
4. **Measure everything.** Boot time, idle RAM, launch latency — in CI.
5. **Ship publicly at M1.** A downloadable beta beats a year of silence.
6. **Never redistribute Apple or Microsoft binaries.** Clean-room reimplementation only.

---

## Licence

GPL-3.0-or-later — see [`LICENSE`](LICENSE). Required by the Linux kernel and archiso.
