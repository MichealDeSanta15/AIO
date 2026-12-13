# Changelog

All notable changes to AIO are recorded here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versioning follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Repository scaffold: plan, architecture, security, memory, compatibility and
  contributing documentation.
- `aio` command with install, run, apps, search, doctor, sandbox, perms, audit,
  memory, snapshot, rollback, dev, session and info subcommands.
- Application registry: one JSON Lines record per app, tagged native, wine or darling.
- Engine adapters for Wine (per-app prefixes, isolated, DXVK-aware) and Darling
  (`.app` bundles, `.dmg` images, `.pkg` archives).
- Sandboxed launch through bubblewrap, with a per-app capability model.
- audit log for installs, launches, sandbox changes and package scripts.
- archiso profile, package list and live-environment setup.
- zram, systemd-oomd, sysctl and nftables configuration.
- Developer scripts: bootstrap, ISO build, QEMU test, CLI install, memory and
  launch benchmarks.
- CLI test suite that runs without root in a temporary directory.
- GitHub Actions: shellcheck, CLI tests with and without jq, ISO build, docs link check.

### Notes
- M0 target: an ISO that boots and runs a real `.exe`. Not yet verified on hardware.

## [0.1.0] - TBD

First public ISO.
