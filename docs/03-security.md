# 03 — Security model

**Goal:** macOS-grade tightness, minus macOS' opacity.
**Threat model:** a malicious `.exe` or `.app` downloaded by a normal user, plus a
compromised app already installed.

---

## 1. Chain of trust

```
UEFI Secure Boot (custom keys enrolled with sbctl)
  └─ signed systemd-boot / UKI
      └─ signed kernel + signed initramfs
          └─ dm-verity root hash (read-only /usr)
```

- `/usr` is a **dm-verity** target: any modification breaks the hash and the system
  refuses to boot that image. This is the macOS Signed System Volume equivalent.
- Updates are delivered as **new verity images**, not as in-place mutations. You cannot
  patch the OS "just this once"; you produce a signed image or you don't change the OS.
- Key material lives off-machine (backup) and on-machine in `/var/lib/aio/keys` with
  `0400` root-only access, never committed to git.

**Solo-practical note:** a self-signed key set means Secure Boot does not vouch for AIO
to the rest of the world. It does mean *your* machine only boots *your* OS, which is the
actual security property you want. Public attestation can come later.

---

## 2. No ambient root

| Old model | AIO model |
|---|---|
| `root` account with a password | `root` login disabled entirely |
| `sudo` grants all capabilities | `opendoas` for the human, scoped commands |
| services run as root | services run with a minimal capability set (`AmbientCapabilities=` + `CapabilityBoundingSet=`) |
| privilege escalation is a shell | privilege escalation is a polkit prompt with a reason string |

Every elevation shows **what** is being granted and **why**, in plain language. A
prompt that says "Firefox wants to install a system service" is a prompt a user can
reason about.

---

## 3. Sandbox by default

Every application runs inside `bubblewrap`. Not optional, not a Flatpak-only feature.

The capability store lives in `/var/lib/aio/caps/<id>.conf`, one flat key=value file
per application, and `cli/lib/sandbox.sh` is the single place that turns it into a
`bubblewrap` argument list. `tests/sandbox-test.sh` substitutes a `bwrap` stub that
records its arguments and asserts on what was really passed, so the guarantees below
cannot silently regress.

```text
aio run app.exe
  └─ bwrap
      --ro-bind /usr /usr
      --ro-bind /etc /etc
      --dev /dev
      --proc /proc
      --tmpfs /tmp
      --tmpfs /var/tmp
      --bind <its own prefix>
      --bind $XDG_RUNTIME_DIR          (Wayland socket, PipeWire)
      --unshare-user --unshare-ipc --unshare-uts --unshare-cgroup
      --unshare-net                    unless network was granted
      --die-with-parent --new-session
      <command>
```

### The capability model

| Capability | Default | Notes |
|---|---|---|
| `gpu` | allowed | required by any graphical application |
| `audio` | allowed | `/dev/snd` |
| `clipboard` | allowed | through the session socket |
| `network` | **denied** | `--unshare-net` is added unless granted |
| `home` | **denied** | the home directory is not bound at all |
| `camera` | denied | |
| `microphone` | denied | |
| `screen` | denied | |
| `usb` | denied | granted per device |
| `input` | denied | **not grantable outside developer mode** |

```bash
aio sandbox firefox --allow network
aio sandbox some-app --deny home
aio sandbox some-app --off          # logged, warned, discouraged
aio sandbox some-app --reset
aio perms some-app                  # plain language
```

### What an app sees by default

| Resource | Default |
|---|---|
| Its own prefix (`C:\` or bundle root) | ✅ |
| System libraries | read-only |
| Session runtime directory | read-write (sockets only) |
| Home directory | ❌ invisible |
| Other apps' prefixes | ❌ |
| Network | ❌ until granted |
| Camera / mic / screen / input | ❌ until granted |
| GPU and audio devices | ✅ |
| USB devices | ❌ until granted |

Every capability change and every sandboxed launch is written to the audit log.

### Security-scoped file grants

The macOS model, done better. When an app needs a file outside its prefix:

1. User picks the file **in the file chooser** (the app never gets a path it guessed).
2. AIO grants a **capability for that specific path**, stored as a token.
3. The grant expires when the app exits unless the user chose "always".
4. Every grant appears in the permissions UI and the audit log.

An app cannot enumerate the home directory to find the file it wants.

### Per-personality isolation

The Windows stack, the macOS stack, and native apps are **separate security domains**.
A compromised `.exe` cannot:

- read a macOS app's memory (separate namespaces, no shared `ptrace`),
- reach the Darling prefix,
- read another Wine prefix,
- touch `/home` outside its grant.

Crossing a domain requires a brokered IPC call that the user can see and refuse.

---

## 4. Privacy gate

Direct equivalent of macOS TCC, but legible.

| Capability | Prompt style |
|---|---|
| Camera | "Photos wants to use your camera" + live indicator in the top bar |
| Microphone | same |
| Screen recording | same, with a persistent indicator |
| Location | same |
| Input monitoring | same, and *never* grantable without dev mode |
| Full disk access | same, revocable, per-app |
| Contacts / calendar / photos | same |

**The fix over macOS:** every app has a single "Permissions" page listing everything it
has ever asked for, what it was granted, when, and a one-click revoke. No opaque
`entitlements.plist`, no "this app needs Full Disk Access and we won't tell you why".

---

## 5. Hardening baseline

| Control | Setting |
|---|---|
| ASLR | full (`kernel.randomize_va_space=2`) |
| W^X | enforced, never disabled |
| CET shadow stack | on (x86-64) |
| Kernel lockdown | `confidentiality` |
| `ptrace` | unprivileged disabled by default (`kernel.yama.ptrace_scope=3`) |
| `dmesg` | restricted (`kernel.dmesg_restrict=1`) |
| Core dumps | disabled for setuid, piped through `systemd-coredump` |
| Kernel pointers | hidden (`kptr_restrict=2`) |
| `/tmp` | `noexec,nosuid,nodev` |
| `unprivileged_userns_clone` | enabled (needed by bwrap) but scoped |
| AppArmor | enforcing, profile per app class |
| Firewall | `nftables`, default-deny inbound, per-app egress policy |
| SSH | not installed by default |

---

## 6. Audit

`/var/log/aio/audit.log` — append-only, JSON lines:

```json
{"t":"2026-12-13T10:00:00Z","ev":"sandbox.deny","app":"steam","path":"/home/u/.ssh","why":"not granted"}
{"t":"2026-12-13T10:00:01Z","ev":"perm.grant","app":"steam","cap":"network","by":"user","ttl":"session"}
```

- Rotated, compressed, never sent anywhere.
- `aio audit` renders it readably; `aio audit --why app` shows a timeline.
- The same log feeds the permissions UI, so the user sees what actually happened rather
  than what the app claimed it would do.

---

## 7. What we deliberately do not do

- **No kernel-level anti-cheat support.** It is a rootkit by design. Out of scope.
- **No disabling Secure Boot for convenience.** Dev mode is explicit and persistent.
- **No silent signature bypass.** Unsigned apps show a permanent banner.
- **No telemetry.** Ever. There is no server to send it to.

---

## 8. Residual risks

| Risk | Reality |
|---|---|
| Wine's `wineserver` is a shared service per prefix | mitigated by one prefix per app |
| Darling's `darlingserver` is user-space and privileged-ish | runs in the app's namespace; audited |
| GPU drivers are large kernel attack surface | unavoidable on any OS; mitigated by timely updates |
| Self-signed Secure Boot does not attest to third parties | accepted; documented |
| Zero-days in Linux | accepted; fastest-updating distro base is the mitigation |
