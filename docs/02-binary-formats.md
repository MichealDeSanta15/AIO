# 02 — Binary formats and loaders

All executables on AIO enter through one of three format handlers, and all three are
wrapped by the same registry and sandbox. There is no path to execution that bypasses
the loader.

## Summary

| Format | Ecosystem | Handler | Engine |
|---|---|---|---|
| ELF | Linux | kernel `binfmt` / ld.so | native |
| PE / COFF (`.exe`, `.dll`, `.msi`) | Windows | `wine` loader | Wine |
| Mach-O (`.app`) | macOS | `dyld` (Darling) | Darling |
| UDIF (`.dmg`) | macOS | image mount + HFS+/APFS read | `aio` helper |
| xar (`.pkg`) | macOS | xar extraction | `aio` helper |
| `AppImage` | Linux | ELF + FUSE mount | native |
| Flatpak / Snap | Linux | sandbox + runtime | native |

## ELF

- Conventional `binfmt_elf` handling; no change.
- `ld.so` compatibility so distro binaries with RPATH/`$ORIGIN` work unmodified.
- IFUNC, TLS, static binaries all fine — nothing to do.
- `AppImage` mounts via FUSE and runs natively; `aio` registers it like any app.

## PE / COFF

Handled entirely by Wine's loader. What `aio` adds:

1. **Per-app prefix creation.** `WINEPREFIX=~/.aio/wine/<id>`, created with the right
   architecture (`WINEARCH=win64`, WoW64 for 32-bit and 16-bit).
2. **DLL override policy.** DXVK and VKD3D-Proton installed into the prefix, ntsync
   enabled for the kernel-side synchronisation primitives.
3. **Registry seeding.** A minimal curated baseline so installers don't stall on missing
   keys — but no magic broad overrides that break apps.
4. **Manifest awareness.** Read the PE's embedded manifest for requested privilege level
   and compatibility shims; apply only what is declared.
5. **Entry registration.** Shortcut, icon, MIME association into the shared registry.

Deliberately **not** done: silent all-app global DLL overrides, a single shared prefix,
`winetricks`-style shotgun fixes applied by default. Those improve one app and break ten.

### 32-bit and 16-bit

Wine 11 (Jan 2026) made the new WoW64 architecture fully supported, bringing 32-bit and
16-bit support without 32-bit system libraries and adding `ntsync`. This removes what used
to be the single biggest packaging headache for a solo maintainer. AIO relies on it and
does **not** ship multilib.

### Anti-cheat

Kernel-level anti-cheat (EAC, BattlEye, Vanguard) requires a Windows kernel driver and
cannot work under Wine. This is documented as out of scope rather than silently failing.
Users see a clear reason in `aio doctor`, not a mystery crash.

## Mach-O

Handled by Darling's `dyld` implementation. What `aio` adds:

1. **Bundle recognition** — `.app` is a directory; the registry points at the executable
   inside and the bundle root for resources.
2. **Info.plist parsing** — identifier, version, minimum OS, document types, URL schemes.
3. **Code signature handling** — verify if present, record the result, do not require it
   (macOS apps on the App Store are ARM64-only and may not run; that is `doctor`'s job to
   explain).
4. **Library cache** — Darling keeps a shared library cache; `aio` presides over building
   it once per release rather than per app.

### `.dmg`

`.dmg` is not an executable format — it is a **disk image** (UDIF container, usually
HFS+ or APFS inside).

`aio install foo.dmg`:

1. Attach read-only (`hdiutil` equivalent in Darling, or `dmg2img` + mount).
2. Locate `.app` bundles, or an `.pkg` inside.
3. Copy the `.app` into the Darling prefix's `/Applications`.
4. Accept any licence agreement **non-interactively** only when it is a standard
   click-through; never bypass a gatekeeper-style signature check silently.
5. Register the app.

This is the least risky part of macOS support and lands first.

### `.pkg`

`.pkg` is a **xar archive** containing `Payload` (a cpio/gzip tree), `Bom`, and `Scripts`.

`aio install foo.pkg`:

1. Unpack `Payload` into the prefix root, honouring the `Bom`.
2. Run `preinstall` / `postinstall` scripts inside the sandbox, with a
   `installer`/`pkgutil`/`launchctl` shim available so common scripts don't fail.
3. Register any apps found.

Scripts are the risk: they assume macOS tooling. The shim layer is a small, documented
surface, and every script execution is logged for `aio doctor`.

## `.app` executables inside `Payload`

Nested bundles are common; extraction is recursive but bounded (depth and size limits) to
prevent archive-bomb behaviour.

## Rejected formats (documented, not supported)

| Format | Why |
|---|---|
| `.msix` / Store apps | requires Windows Store licensing and infrastructure |
| `.appx` | same |
| Universal macOS ARM64-only binaries on x86-64 | needs a translator; partial via QEMU-user |
| macOS kernel extensions (`.kext`) | kernel-level, impossible by design |
| Windows kernel drivers (`.sys`) | kernel-level, impossible by design |

These appear in `aio doctor` with a plain-English reason, so users are never left guessing.

## Loader security invariants

1. Every mapped executable page comes from a format handler that has parsed the file.
2. No `execve` from a temp directory, from `/proc/*/mem`, or from a network mount.
3. `noexec` on `/tmp`, `/var/tmp`, home by default (opt-out per app via `aio sandbox`).
4. W^X is never disabled, including inside Wine and Darling.
5. Signature status is recorded on every launch and visible in `aio apps`.
