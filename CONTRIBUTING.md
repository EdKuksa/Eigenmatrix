# Contributing to Eigenmatrix

Contributions, bug reports and documentation improvements are welcome. This
page explains how to run the checks, what the codebase expects, and how
contributions are licensed.

## Host requirements

To run the checks and integration tests you need:

- Linux with `bash` 4.4 or newer for `eigenmatrix` and the static checks
  (`bash` 5.1 or newer for `test/run.sh`) and the GNU basic programs
  ([docs/hosts.md](docs/hosts.md)).
- `docker` (Engine 25+) and the `docker compose` plugin (tested with 2.40+).
- `jq`, `curl`, `openssl`, `git`, `python3` (used by `test/fake-registry.py`
  and test helpers), and `script` (from `util-linux`, used by `boot-locked`).
- Go 1.23 or newer (optional, only required to run `tui` unit tests or rebuild
  the static binaries in `bin/` with `./tui/build.sh`).
- About 2 GB of free disk space for container images and a scratch folder on a
  local disk (not `tmpfs`, such as `/var/tmp/...`).
- Root privileges (or `sudo -E`) for scenarios that mount `tmpfs` or switch
  UIDs (encrypted secrets, boot lock, permissions and `MEDIA_DIR` tests).
  Non-root runs skip those scenarios unless `--no-skips` is passed.

## Static checks

These need no Docker and run in a few seconds. Run all seven before opening a
pull request:

    bash -n eigenmatrix
    test/check-settings.sh
    test/check-links.sh
    test/check-recipes.sh
    test/check-bounds.sh
    test/check-doctor-ids.sh
    test/check-tui.sh

What they verify:

- `bash -n eigenmatrix`: shell syntax.
- `test/check-settings.sh`: `SETTINGS_TABLE` in `eigenmatrix`, both example
  files (`config.example.env`, `integrations.example.env`), setting references
  in `README.md` and `docs/`, `release.json`, `components.lock` (regenerated
  with `test/make-manifest.sh`), `topologies.json`, and `docs/reference.md`
  (regenerated with `test/make-reference.sh > docs/reference.md`).
- `test/check-links.sh`: every relative link and heading anchor across
  `README.md`, `SECURITY.md`, `CONTRIBUTING.md`, `docs/`, `test/`, `contrib/`,
  example files and `eigenmatrix`.
- `test/check-recipes.sh`: reverse-proxy examples in `docs/reverse-proxy.md`.
- `test/check-bounds.sh`: container resource and hardening tables match the
  code and docs.
- `test/check-doctor-ids.sh`: every `doctor` check ID is documented in
  [docs/monitoring.md](docs/monitoring.md).
- `test/check-tui.sh`: `bin/SHA256SUMS` matches the committed static Linux
  `amd64`/`arm64` TUI binaries in `bin/`, every setting and doc reference in
  `tui/internal/guides/` resolves against `SETTINGS_TABLE` and `docs/`, and
  `cd tui && go vet ./... && go test ./...` passes when Go 1.23+ is installed
  ([docs/tui.md](docs/tui.md)).

## Integration tests

`test/run.sh` runs `eigenmatrix` against real containers on spare ports in an
isolated scratch directory ([test/README.md](test/README.md)):

    test/run.sh --quick                 # smoke set (about 10 minutes)
    test/run.sh --area settings         # scenarios for one area (--areas lists all)
    test/run.sh --area backup,secrets   # multiple areas
    test/run.sh --no-skips              # full suite; any skip fails the run
    test/distro.sh                      # quick set across supported distro userlands

When running alongside other Docker stacks, choose an isolated prefix, port
range and local scratch path (for example `MXT_PREFIX`, `MXT_PORT_BASE` and
`MXT_SCRATCH=/var/tmp/...`), and run `test/run.sh --clean` if you used
`--keep` while debugging.

## Code and documentation conventions

- **Bash 4.4 compatibility:** `eigenmatrix` must run under bash 4.4.23
  (`test/distro.sh` verifies this).
- **Safe file permissions:** run `umask 022` before writing files or making
  commits.
- **Settings table rule:** every user-visible setting must be declared in
  `SETTINGS_TABLE`, offered in `config.example.env` or
  `integrations.example.env` (when `shown`), documented in `docs/`, and
  reflected in `docs/reference.md` (`test/make-reference.sh > docs/reference.md`).
- **Service-writable folders:** root must not read from, write into, delete in,
  or `chown` inside a service-writable folder as root; drop to the service user
  or use link-safe helpers ([docs/security.md](docs/security.md#what-a-service-puts-in-its-own-folder)).
- **Documentation style:** short, plain sentences; one topic per page, linking
  to other pages instead of repeating large blocks. Use `example.com` in
  documentation and `mx-test.internal` in runnable tests. Never include real
  domains, IP addresses or personal details.

## Commits

Keep commits small and focused, with clear plain commit messages describing
what changed and why.

## Licence

Eigenmatrix is licensed under the
[GNU Affero General Public License v3.0 (AGPL-3.0-or-later)](LICENSE.md). By
submitting a contribution, you agree that your contribution is licensed under
the same terms.
