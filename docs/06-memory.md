# 06 — Memory management

Windows' reputation for eating RAM is not really the kernel. It is:

1. unbounded background services
2. a pagefile that thrashes before the system admits pressure
3. no useful memory-pressure signal to applications
4. per-app working sets that grow without bound

AIO fixes all four with existing Linux mechanisms and ships the measurements.

---

## Targets

| Scenario | Target | Measured by |
|---|---|---|
| Lite session idle (Hyprland) | **≤ 400 MB** | `scripts/bench-memory.sh` |
| Full session idle (Plasma 6) | **≤ 1.0 GB** | same |
| Idle + 5 background apps | ≤ 1.5 GB | same |
| App launch (cold, native) | ≤ 800 ms | `scripts/bench-launch.sh` |
| App launch (cold, Wine) | ≤ 2.5 s | same |
| Boot to desktop | ≤ 15 s | `systemd-analyze` |
| Min usable RAM | 4 GB | VM test matrix |
| Comfortable RAM | 8 GB | — |

These numbers go in the README when they are *actually measured*, never before.

---

## Mechanisms

### 1. zram instead of a swap file

```ini
# /etc/systemd/zram-generator.conf
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
```

Compressed swap in RAM at ~3:1 typical ratio. A 4 GB machine effectively gets ~1.5 GB
of extra headroom **without touching the disk**, which is the entire difference between
"usable on 4 GB" and "thrashing".

Disk swap is configured but with a very low priority — a last resort, not a habit.

### 2. PSI-driven reclaim, before OOM

```ini
# /etc/systemd/oomd.conf
[OOM]
SwapUsedLimit=90%
DefaultMemoryPressureDurationSec=20s
```

```ini
# per-app slice
[Slice]
MemoryHigh=2G
MemoryMax=3G
```

`MemoryHigh` is the key: it triggers **throttling and reclaim** rather than a kill. An
app that is being a memory hog slows down before it dies, which is what users actually
want. Windows has no equivalent soft limit.

### 3. Per-app memory budget

Every app launched by `aio` gets its own scope with `MemoryHigh`. Consequences:

- a runaway `.exe` slows itself, not the machine
- a Linux compile cannot be starved by a background macOS app
- the launcher can display live per-app usage
- `systemd-oomd` kills the *culprit*, not the largest victim

### 4. Unified page cache

One kernel page cache serves native, Wine and Darling reads. A file touched by all three
is read from disk once. On a machine running cross-ecosystem workloads this is a
significant, free win that three VMs cannot match.

### 5. btrfs zstd compression

```ini
# /etc/mkinitcpio.conf / mount options
compress=zstd:3,noatime,ssd,discard=async
```

Smaller on-disk footprint → smaller page-cache footprint → less pressure for the same
working set. Also less I/O and longer SSD life.

### 6. Aggressive service trimming

Every disabled unit is memory returned to the user, permanently:

| Disabled by default | Rationale |
|---|---|
| `bluetooth` | enable on demand via `aio enable bluetooth` |
| `cups`, `avahi` | enable when a printer is added |
| `ModemManager` | rarely needed |
| `packagekit` | replaced by `aio` |
| `tracker` / indexers | opt-in, never on by default |
| `snapd` | not shipped |
| telemetry of any kind | never shipped |

Measured with `systemd-analyze blame` and `ps_mem` before and after in CI.

### 7. Copy-on-write sharing across runtimes

- Wine prefixes reflink from a shared read-only baseline (btrfs)
- Darling's library cache is built once per release and shared
- KSM enabled for identical runtime pages when RAM is tight

Three runtimes, one physical copy of each shared library.

---

## The CI harness (the part Windows has never had)

`scripts/bench-memory.sh`:

1. Boot the ISO in a VM with a fixed 4 GB RAM allocation.
2. Measure idle.
3. Launch a scripted workload until OOM.
4. Assert:
   - no app is killed before it received a pressure warning
   - idle RAM is under target
   - reclaim (not kill) happened first
5. Emit a JSON report; CI fails on regression against the previous release.

This is the concrete, testable difference from Windows. "Feels lighter" is not a claim
we make; a number is.

---

## What we will not do

| Tempting | Why not |
|---|---|
| Custom memory allocator in the kernel | no measurable gain, enormous risk |
| Disabling swap entirely | zram is better, and 4 GB machines need it |
| `vm.swappiness=0` cargo cult | modern kernels handle this correctly |
| Killing apps silently | macOS' jetsam does this; users hate it |
| Marketing a "RAM cleaner" | it is always a lie |

---

## Reporting

`aio memory` shows:

```
SESSION   Full (Plasma 6)
TOTAL     15.4 GB
USED       1.9 GB
CACHE      6.1 GB (evictable)
ZRAM       0.4 GB compressed from 1.2 GB

TOP BY APP
  wine:steam        412 MB  (limit 3.0 GB)
  darling:VLC       188 MB  (limit 2.0 GB)
  plasma-shell      290 MB
```

Live, per-app, honest. Including the compatibility stacks — which no other OS does.
