# 04 — Compatibility

How `.exe`, `.dmg`, `.pkg`, `.app` and native binaries are handled, what actually works,
and what never will.

---

## 1. The compatibility matrix

| Category | Engine | Works | Speed | Notes |
|---|---|---|---|---|
| Linux CLI + GUI | native | 100% | 100% | nothing in the way |
| Linux Steam/Proton games | native + Proton | 90%+ | 100% | Proton is already Wine |
| Windows CLI tools | Wine | 95% | ~99% | best case |
| Windows GUI apps | Wine | 80–90% | 95%+ | Office, Photoshop-class mostly yes |
| Windows games (no anti-cheat) | Wine + DXVK | 85–95% | 90–100% | the Proton story |
| Windows games (anti-cheat) | — | 40–60% | — | kernel drivers; documented as unsupported |
| Windows 32-bit | Wine WoW64 | 90% | ~98% | Wine 11 made this native-ish |
| Windows 16-bit | Wine WoW64 | partial | — | legacy, works for some installers |
| macOS CLI | Darling | 80–90% | 90%+ | `brew` binaries, scripts, dev tools |
| macOS GUI simple | Darling | 50–70% | 80%+ | TextEdit, Stickies, simple apps |
| macOS GUI complex | Darling | 30–50% | 60–80% | climbing with upstream |
| macOS SwiftUI apps | Darling | 20–40% | — | improving via OpenSwiftUI |
| `.dmg` install | AIO helper | ~95% | — | image mount + extract |
| `.pkg` install | AIO helper | ~90% | — | payload + scripts, script shims |
| macOS ARM64 binary on x86-64 | QEMU-user | partial | 60–80% | instruction translation |

---

## 2. Windows

### 2.1 Engine configuration

```ini
# per-app prefix, created by `aio`
WINEARCH=win64            # WoW64 gives us 32-bit and 16-bit too
WINEPREFIX=~/.aio/wine/<id>
WINEDLLOVERRIDES=         # empty by default — no shotgun overrides
WINEFSYNC=1 / ntsync=1    # kernel sync primitives
DXVK_HUD=0
```

Graphics stack: DXVK for D3D9/10/11, VKD3D-Proton for D3D12, Wine-Wayland for windows,
PipeWire for audio, GameMode optional for gaming sessions.

### 2.2 Per-app prefixes, not one `~/.wine`

| Shared prefix | Per-app prefix (AIO) |
|---|---|
| one app's broken DLL override breaks all | isolated |
| one app's registry damage breaks all | isolated |
| no security boundary | sandbox boundary |
| one corruption = reinstall everything | delete one directory |

Cost: disk. Mitigation: btrfs reflinks make an "empty" prefix copy-on-write and nearly
free; a shared read-only baseline layer holds the common runtime.

### 2.3 Install flow

```
double-click setup.exe
  └─ aio install setup.exe
      ├─ identify PE arch + manifest
      ├─ create prefix (reflink from baseline)
      ├─ install DXVK/VKD3D into prefix
      ├─ run installer inside bwrap, no network unless granted
      ├─ scan for created .exe targets
      └─ register shortcuts + icons
```

Uninstall is `aio remove <id>` → delete prefix → registry entry removed.

### 2.4 What breaks and why

| Symptom | Cause | `aio doctor` says |
|---|---|---|
| Game exits at launch | anti-cheat kernel driver | "Requires a Windows kernel driver. Not supported." |
| Installer hangs | missing .NET runtime | "Needs .NET 4.8 — aio install dotnet48" |
| Blank window | missing GPU feature | "D3D12 feature level mismatch — try aio run --vkd3d" |
| Licence error | DRM service | "Requires an online DRM service that does not run here." |

`doctor` never says "unknown error". It maps the top ~50 known failure classes and says
something actionable.

---

## 3. macOS

### 3.1 `.dmg`

Not an executable — a UDIF disk image containing HFS+ or APFS.

```
aio install Foo.dmg
  ├─ attach read-only (Darling hdiutil shim, or dmg2img fallback)
  ├─ scan for *.app bundles and *.pkg
  ├─ copy .app to prefix /Applications
  ├─ accept click-through licence non-interactively
  ├─ eject
  └─ register
```

### 3.2 `.pkg`

A xar archive: `Payload` (cpio.gz tree), `Bom`, `Scripts/`.

```
aio install Foo.pkg
  ├─ xar -xf into temp
  ├─ unpack Payload honouring Bom
  ├─ provide installer / pkgutil / launchctl shims
  ├─ run preinstall + postinstall in sandbox
  ├─ log every script action for doctor
  └─ register any apps found
```

Script failures are the most common `.pkg` failure. They are logged, not swallowed.

### 3.3 `.app`

The bundle is the unit. AIO reads `Info.plist` for:

- `CFBundleIdentifier` → registry id
- `CFBundleExecutable` → launch target
- `LSMinimumSystemVersion` → compatibility warning
- `CFBundleDocumentTypes` / `CFBundleURLTypes` → MIME and URL associations
- `LSArchitecturePriority` → whether the binary matches the host ISA

### 3.4 The honest macOS ceiling

- **CLI tools: genuinely good.** Most Homebrew-installed binaries are just mach-o
  executables linked against libSystem. Darwin handles them well.
- **Simple GUI: workable.** Simple AppKit apps run.
- **Complex GUI: partial.** Anything touching Metal, modern SwiftUI, or private
  frameworks is a coin flip. Improving monthly upstream.
- **App Store apps: often won't run.** They are ARM64-only and signed; on x86-64 this
  needs translation, and on ARM64 Darling needs the matching code paths.

We surface this **before** the user installs: `aio install Foo.dmg` prints a predicted
compatibility level and the reason, and still installs if the user insists.

---

## 4. Clipboard, drag-and-drop, and URLs across stacks

| Bridge | Mechanism |
|---|---|
| Clipboard | `wl-clipboard` as the single source of truth; Wine and Darling clients poll/push through it |
| Drag and drop | Wayland DnD; a small shim converts Wine's OLE DnD and Cocotron's pasteboard types |
| File associations | registry MIME map, one per extension, priority Native → Wine → Darling |
| URL schemes (`http:`, `mailto:`) | registry handler table, user-configurable |
| Notifications | `org.freedesktop.Notifications` for all three |

The bridges are small, well-tested, and the most visible part of "it feels like one OS".

---

## 5. Compatibility database

Local JSON, shipped with the OS, extended by the community:

```json
{
  "app": "Photoshop 2021",
  "source": "wine",
  "rating": "silver",
  "notes": "installer needs --no-sandbox; GPU accel off"
}
```

`aio doctor` consults it. Ratings: **platinum / gold / silver / bronze / broken**.
Users can submit entries; the list lives in the repo and ships in each release. This is
AIO's version of Darling's AppDB and Wine's AppDB, unified.

---

## 6. Explicitly out of scope

- Windows kernel drivers (`.sys`) and kernel anti-cheat.
- macOS kernel extensions (`.kext`).
- macOS Metal-only apps that require Apple GPU features absent from the host.
- Apple-signed App Store DRM.
- Any attempt to run macOS' own system binaries from Apple's install media.

Each is documented here so it is a **decision**, not a surprise.
