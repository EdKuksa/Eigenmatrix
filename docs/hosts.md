# Supported hosts

Eigenmatrix is a Bash CLI paired with verified prebuilt static Go TUI binaries
(`bin/eigenmatrix-tui-linux-{amd64,arm64}`) and pinned manifests
(`components.lock`, `release.json`, `topologies.json`). It drives Docker on a
Linux host with the programs below. This page covers host requirements, tested
systems, expected platforms, and unsupported setups.

## What it needs

- **bash 4.4** or newer. `eigenmatrix` checks this first and refuses older
  shells.
- **The GNU basic programs:** GNU coreutils (or uutils coreutils on Ubuntu
  26.04), GNU findutils, util-linux, GNU tar 1.28+, `sed`, `grep`, `awk`,
  `gzip`, `curl`, and `openssl` 1.1.1+. Busybox's equivalents (Alpine's
  defaults) are refused before any command runs, naming what is missing.
- **util-linux helpers:** `setpriv` when running as root (to access
  service-writable folders as `RUN_UID`), plus `findmnt` and `mountpoint` when
  secrets are kept encrypted on disk
  ([security.md](security.md#secrets-kept-encrypted-on-disk)).
- **Docker Engine 25** or newer (API `1.44`). Older daemons are refused.
- **The `docker compose` plugin:** tested with Compose 2.40+. Older 2.x
  releases work with a one-time warning, but also restart dependent services
  when a service restarts (which the restart rules in
  [updating.md](updating.md#what-restarts-when) do not expect).
- **64-bit Linux CPU:** x86-64 (`amd64`) or 64-bit ARM (`arm64`). Every pinned
  image, `age`, and the prebuilt TUI binaries ship for both.

Install Docker from Docker's own packages
(<https://docs.docker.com/engine/install/>). Some distro packages lag behind:
Debian 13's `docker-compose` is Compose 2.26, and Debian 12's `docker.io` is
Docker 20.10 without the Compose plugin (unusable). Ubuntu's `docker.io` and
`docker-compose-v2` are recent enough.

## Tested

`test/run.sh --quick` passes under each of these userlands via `test/distro.sh`
([test/README.md](../test/README.md#other-distributions)):

| System | bash | coreutils | util-linux | OpenSSL | tar |
|---|---|---|---|---|---|
| Debian 13 | 5.2.37 | 9.7 | 2.41.5 | 3.5 | 1.35 |
| Debian 12 | 5.2.15 | 9.1 | 2.38.1 | 3.0 | 1.34 |
| Ubuntu 26.04 | 5.3.9 | uutils 0.10.0 | 2.41.3 | 3.5 | 1.35 |
| Ubuntu 24.04 | 5.2.21 | 9.4 | 2.39.3 | 3.0 | 1.35 |
| Ubuntu 22.04 | 5.1.16 | 8.32 | 2.37.2 | 3.0 | 1.34 |
| AlmaLinux 9 | 5.1.8 | 8.32 | 2.37.4 | 3.5 | 1.34 |
| Fedora (`fedora:latest` in `test/distro.sh`, e.g. Fedora 45) | 5.3.15 | 9.11 | 2.42.4 | 4.0 | 1.35 |
| Alpine 3.25 with the GNU programs | 5.3.9 | 9.11 | 2.42.4 | 3.5 | 1.35 |
| bash 4.4 (Alpine with the GNU programs) | 4.4.23 | 9.11 | 2.42.4 | 3.5 | 1.35 |

Each row runs that distribution's userland inside a container on one x86-64
host sharing the host kernel, Docker 29.8 daemon, Docker CLI, and Compose
2.40.3 (in the bash 4.4 row, `eigenmatrix` runs under bash 4.4.23 while the
harness uses a newer bash). It does not test the distro's kernel, systemd init,
distro Docker packages, SELinux/AppArmor, or host-mount/host-port scenarios.
Note that `test/distro.sh` tracks floating `fedora:latest` for the Fedora row.

The full test suite runs on Unraid (bash 5.3, Docker 29, Compose 2.40).

## Expected to work

- Other glibc Linux distributions with bash 4.4+, GNU basic programs, and
  Docker's own packages (Rocky Linux, openSUSE, Arch, and similar; for
  SELinux-enforcing distros see [SELinux](#selinux)).
- 64-bit ARM (`arm64`), such as a 64-bit Raspberry Pi 4 or 5: every pinned
  image, `age`, and `bin/eigenmatrix-tui-linux-arm64` provides an `arm64`
  build.
- Alpine with GNU programs installed:
  `apk add bash coreutils findutils util-linux util-linux-misc tar gzip grep sed gawk curl openssl`.

## Not tested

- Real reboots with the boot units (`contrib/systemd/eigenmatrix-secrets.service`
  and `contrib/systemd/eigenmatrix-backup.timer` pass `systemd-analyze verify`,
  but have not run under a live systemd reboot).
- A real host with SELinux enforcing ([below](#selinux)).
- Running `eigenmatrix` through `sudo` ([below](#sudo)).
- Docker Engine 25–28 and Docker Compose older than 2.40.

## Not supported

- **32-bit ARM:** upstream Synapse, Element, LiveKit, and bridge images do not
  publish 32-bit ARM builds.
- **Rootless Docker** and **user namespace remapping** (`userns-remap`): files
  on the host map to different UIDs than `RUN_UID`, and secrets cannot mount
  into memory. Refused.
- **Remote Docker daemon (`DOCKER_HOST` / non-local context):** `eigenmatrix`
  writes and bind-mounts local folders on this host. Refused.
- **Docker Desktop:** runs containers inside a VM with different file
  ownership. Refused.
- **Podman** (via its `docker` CLI or Docker API): containers, users, and
  mounts differ. Refused.
- **Busybox basic programs** (default Alpine): see
  [What it needs](#what-it-needs).
- **IPv6-only hosts:** `BIND_ADDRESS` and internal listeners use IPv4. A host
  without IPv6 is fine.
- **`DATA_DIR` on a network share** (NFS, SMB/CIFS): PostgreSQL needs a local
  file system. Not refused, but unsafe. `MEDIA_DIR` may live on a network share
  ([storage.md](storage.md#network-shares)).

Mutating commands refuse unsupported Docker setups; read-only commands
(`status`, `doctor`, and similar) check only the Engine version.

## Docker from a snap

Docker installed as a snap (`snap install docker`) can bind-mount only under
`/home`, plus `/media` and `/mnt` when its `removable-media` interface is
connected. Keep `DATA_DIR`, `SECRETS_DIR`, and the checkout there (not
`/opt/eigenmatrix`), and replace `docker.service` with
`snap.docker.dockerd.service` in `contrib/systemd/` units. `eigenmatrix` warns
when `docker info` reports snap Docker. Not tested.

## SELinux

On an SELinux-enforcing host (Fedora, RHEL, Rocky Linux, AlmaLinux), containers
can read only files labelled for container access. Unlabelled bind mounts
(`DATA_DIR`, `SECRETS_DIR`, generated configs) are blocked.

Set `BIND_SELINUX_LABEL=shared` in `config.env` to add Docker's `:z` label to
every bind mount. Because Compose `secrets:` mounts are not relabelled by
Docker, commands that write configuration (`up`, `init`, `render`, and similar)
also run `chcon -R -t container_file_t` on `SECRETS_DIR`, and an encrypted
in-memory `tmpfs` secrets store is mounted with that label directly. Note that
`:z` relabels every file inside a bind mount on the host, which may take time on
a large media store.

With `BIND_SELINUX_LABEL` off (default), `up` and `doctor` warn when SELinux is
enforcing and Docker applies it to containers. To apply persistent labels that
survive `restorecon` / `fixfiles` yourself, label both `DATA_DIR` and
`SECRETS_DIR`:

    semanage fcontext -a -t container_file_t '/srv/matrix/data(/.*)?'
    restorecon -R /srv/matrix/data

An encrypted `tmpfs` secrets store is recreated on every unlock and receives the
default `tmpfs` label unless `BIND_SELINUX_LABEL=shared` is set. SELinux
enforcing has not been tested on a real host.

## Sudo

When run as root, `eigenmatrix` refuses a checkout, settings file, or `custom/`
owned by another user ([security.md](security.md)), because its owner could
modify what root executes. Either clone and run as root (`sudo git clone ...`),
or run without `sudo` as the checkout's owner in the `docker` group. When run
through `sudo`, services run as the invoking `sudo` user unless `RUN_UID` and
`RUN_GID` override it ([setup.md](setup.md)).
