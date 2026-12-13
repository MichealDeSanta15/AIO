# 07 — Customisation and developer experience

The Linux soul of AIO. Everything is a file, everything is scriptable, and none of it
requires a reboot.

---

## 1. Declarative system configuration

The entire system state is described by versioned files:

```
/etc/aio/
├── system.toml        # session, hostname, timezone, kernel params
├── packages.toml      # explicit package list (pacman + AUR + AIO repo)
├── security.toml      # sandbox defaults, permissions, firewall
├── desktop.toml       # theme, keybinds, panels, tiling
├── engines.toml       # wine/darling tuning, default overrides
└── apps.d/            # per-app overrides, one file each
```

```bash
aio apply              # converge system to the declared state
aio diff               # show what would change
aio rollback           # revert to the previous snapshot
```

**For non-developers:** the Settings app edits these files through a UI, and still shows
the resulting diff before applying. A Windows user never has to see TOML; a Linux user
never has to use the GUI.

---

## 2. Snapshots and atomic updates

btrfs subvolumes:

```
@            /            (writable, small)
@usr         /usr         (dm-verity, read-only)
@home        /home
@var         /var
@snapshots   /.snapshots
```

```bash
aio snapshot "before kernel 6.x"
aio update                 # download, build new image, snapshot, switch on reboot
aio rollback               # previous snapshot, instantly
```

Updates never leave the system in a half-configured state. There is no "configuring
updates 47%, do not turn off your computer".

---

## 3. Everything scriptable

| Component | How |
|---|---|
| Shell | any; `bash`, `zsh`, `fish`, `nushell` all ship |
| Window manager | Plasma (KWin) or Hyprland, per user, switchable at login |
| Keybinds | text config, live reload |
| Theme | one theme file drives Qt, GTK, Win32 and Cocotron |
| Panels / bars | composable, not fixed |
| Launcher | scriptable plugin model |
| Notifications | `notify-send`, scriptable |
| Power / session | systemd units, user-editable |

There is no locked setting. Anything the Settings app can do, a file can do.

---

## 4. Dev mode

`aio dev on` — a single, clearly-marked, persistent switch that:

- disables the signature requirement (with a permanent banner)
- allows `ptrace`
- enables eBPF and kprobes
- enables a root shell
- allows kernel module loading
- logs everything to the audit log

Turning it off restores the hardened defaults. The banner makes it impossible to forget.

---

## 5. `aio build` — one tree, three targets

The feature nobody else has.

```bash
aio build --target elf     # native Linux binary
aio build --target pe      # Windows .exe
aio build --target macho   # macOS binary
aio build --all            # all three, one command
aio build --list           # which toolchains this machine actually has
```

A developer can ship to all three ecosystems and test all three **on one machine**
— no Mac, no Windows box, no CI matrix.

### How it works

`aio build` resolves a compiler per target and refuses to lie about what is available:

| Target | Ecosystem | Preferred toolchain | Alternatives |
|---|---|---|---|
| `elf` | Linux | `zig cc -target x86_64-linux-gnu` | `cc`, `gcc`, `clang` |
| `pe` | Windows | `zig cc -target x86_64-windows-gnu` | `x86_64-w64-mingw32-gcc`, `clang --target=` |
| `macho` | macOS | `zig cc -target x86_64-macos-none` | `osxcross` clang, `clang --target=` |

**zig is preferred because it covers the whole matrix with one binary.** One package,
no per-ecosystem setup, no 20 GB of SDKs. Override any target with `AIO_CC`,
`AIO_CC_PE` or `AIO_CC_MACHO`.

Languages: C, C++, Rust (via `cargo --target`) and Go (via `GOOS`/`GOARCH`, which
needs no cross toolchain at all for pure-Go programs).

### Verified output

Run on a single machine, from one `hello.c`:

```
$ aio build --all --out build hello/
==> Building elf (Linux (ELF))
wrote build/elf/hello
==> Building pe (Windows (PE))
wrote build/pe/hello.exe
==> Building macho (macOS (Mach-O))
wrote build/macho/hello

  3 built  0 skipped  0 failed
```

Confirmed by inspecting the magic bytes, not by trusting the exit code:

| Output | Format | Magic |
|---|---|---|
| `build/elf/hello` | ELF | `7f454c46` |
| `build/pe/hello.exe` | PE | `4d5a` |
| `build/macho/hello` | Mach-O | `cffaedfe` |

`tests/build-test.sh` asserts exactly these bytes, so the claim cannot silently rot.
It skips cleanly when no toolchain is installed.

This is the practical answer to "development like Linux" and it is genuinely unique.

---

## 6. Package management

```bash
aio install firefox             # from the AIO/pacman repos
aio install --aur <pkg>         # AUR
aio install setup.exe           # Windows engine
aio install Foo.dmg             # macOS engine
aio install ./App.AppImage      # AppImage, registered
aio install --flatpak <id>      # Flatpak
aio search blender              # across all sources
```

One command, one namespace, five sources. The registry records which source owns each
app so updates and removals are unambiguous.

---

## 7. SDK and docs

- **AIO SDK** — headers, pkg-config files, cross-toolchains, sample projects for all
  three targets.
- **`aio new app`** — scaffold a cross-platform project that builds for all three.
- **Docs site** — generated from `docs/`, versioned with releases.
- **Compatibility DB** — shipped JSON, community-extensible (see `docs/04`).

---

## 8. Why this beats plain Arch

| Plain Arch | AIO |
|---|---|
| install Wine yourself, tune prefixes yourself | `aio install app.exe` |
| install Darling yourself, fight the build | bundled, tested |
| choose and harden your own security | hardened defaults, measured |
| tune zram/oomd yourself | tuned, benchmarked, regression-tested |
| one target per build | three targets from one tree |
| no unified app list | one registry across five sources |

AIO is Arch with the cross-ecosystem work pre-done and the sharp edges filed off —
while remaining fully scriptable at every level.
