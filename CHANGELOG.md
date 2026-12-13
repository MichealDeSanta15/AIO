# Changelog

All notable changes to AIO are recorded here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versioning follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Desktop integration: an "Install with AIO" action, MIME detection by real magic
  numbers (`koly` for `.dmg`, `xar!` for `.pkg`), and a script that registers
  them. Double-clicking a Windows or macOS installer now works.
- `scripts/check-package-names.sh`: verifies the ISO package list against the
  public Arch API, so a typo is caught without a synchronised pacman database.
- `scripts/lint-hazards.sh`: static guards for the failure modes that appear only
  on GNU userland: `head`/`grep -q` in pipelines under `pipefail`, command
  substitution inside `local`, non-ASCII characters, and scripts that are not
  executable in the git index.
- `scripts/prepare-engines.sh`: creates the Wine baseline environment, stages
  DXVK and VKD3D from upstream releases, detects ntsync, and initialises the
  Darling prefix. Called by `aio install wine` and during image build.
- `scripts/fix-exec-bits.sh`: sets and verifies executable bits in the git index,
  which Windows cannot record on its own.
- `usable_python3()`: a Store-stub-aware interpreter probe. Windows ships a
  `python3` alias that exists on PATH and always fails.
- Repository scaffold: plan, architecture, security, memory, compatibility and
  contributing documentation.
- `aio` command with install, run, apps, search, doctor, compat, build, sandbox,
  perms, audit, memory, snapshot, rollback, dev, session and info subcommands.
- Application registry: one JSON Lines record per app, tagged native, wine or darling.
- Forgiveness in lookups: `testapp`, `test-app` and `Test App` all resolve.
- Engine adapters for Wine (per-app prefixes, isolated, DXVK-aware) and Darling
  (`.app` bundles, `.dmg` images, `.pkg` archives).
- `aio build`: one source tree compiled to ELF, PE and Mach-O. Verified by magic
  bytes in the test suite.
- `aio compat`: query the shipped compatibility database, with ratings, stats and
  a list of what is known not to work and why. Compatibility is predicted before
  an install begins.
- A real per-app capability model: stored per application, enforced by bubblewrap,
  and visible in `aio sandbox` and `aio perms`. Network and the home directory are
  denied by default; input monitoring is not grantable outside developer mode.
  `tests/sandbox-test.sh` inspects the real argument list to keep this honest.
- Sandboxed launch through bubblewrap, with a per-app capability model.
- audit log for installs, launches, sandbox changes and package scripts.
- archiso profile with UEFI systemd-boot entries, verified package names and
  current boot modes.
- `scripts/validate-profile.sh` and `scripts/stage-profile.sh`: the ISO is
  validated and assembled from the tree, so it cannot drift from the source.
- zram, systemd-oomd, sysctl and nftables configuration.
- PKGBUILD and a package/repository generator.
- Developer scripts: bootstrap, ISO build, QEMU test, CLI install, memory and
  launch benchmarks, dev-check.
- Documentation: `docs/BUILDING.md`, including how to work from Windows.
- GitHub Actions: shellcheck, CLI tests with and without jq, triple-target build
  test, ISO build, docs link check.

### Fixed
- Security: the network was never actually isolated. The capability model existed
  only as an in-memory default and was neither stored nor enforced, so every
  application shared the host network namespace and could reach the whole system.
  Capabilities now live in `/var/lib/aio/caps/<id>.conf` and drive the real
  bubblewrap argument list, with `--unshare-net` by default.
- Performance: capabilities were read through command substitution, so the cache
  was discarded on every call and one launch spawned over a hundred processes.
  They are now loaded once into a global array.
- Security: `bwrap --setenv` was being passed `VAR=value` as one argument, which
  sets a variable literally named `WINEPREFIX=/path`. Now passed as two arguments.
- The no-jq registry fallback did not unescape JSON, so Windows paths
  (`C:\app\app.exe`) arrived with doubled backslashes. Now unescaped.
- plist parsing silently failed when `python3` was present but errored, losing the
  bundle name and identifier. Now tries `plutil`, then Python, then two XML paths.
- `aio doctor` no longer fails on a development machine; use `--strict` for that.
- Registry lookups no longer abort the CLI under `set -e` when nothing matches.
- Piping into `grep -q` or `head` under `pipefail` is racy and can abort a command
  with no message on GNU systems. All occurrences fixed and guarded by lint.
- ISO package list: five names did not exist (`doas`, `calamares`,
  `libva-mesa-driver`, `dxvk`, `dmg2img`). Corrected or documented as AUR-only.
- Cross-platform safety: all scripts are ASCII, so they run on any console encoding.

### Notes
- M0 target: an ISO that boots and runs a real `.exe`. Not yet verified on hardware.
- macOS application IDs are derived from the friendly name, not the reverse-DNS
  bundle identifier, because users type the id.

## [0.1.0] - TBD

First public ISO.
