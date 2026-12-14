<div align="center">

<h1>nfs-server-docker</h1>

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://github.com/yrmuq/nfs-server-docker/blob/main/LICENSE)
[![Image](https://img.shields.io/badge/ghcr.io-image-2496ED?logo=docker&logoColor=white)](https://github.com/yrmuq/nfs-server-docker/pkgs/container/nfs-server-docker)

</div>

---

> [!NOTE]
> This image is in active development. Behavior and the `NFS_EXPORTS` format can change between builds.

---

An NFSv4.2 server in one container. It loads the host `nfs` and `nfsd` modules, then serves the export list from `NFS_EXPORTS`, so the service runs without a separate init container. The image uses Ubuntu 26.04 with `nfs-kernel-server` and keeps the server on TCP port `2049`.

---

## Features

- NFSv4.2 only. Clients use TCP port `2049`. NFS v2 and v3 stay off, so `rpcbind` is not required.
- The server container loads the host `nfs` and `nfsd` modules.
- The export list comes from `NFS_EXPORTS`. A mounted `/etc/exports` is used when that variable is empty.
- Published images cover `x86_64` and `arm64`.

---

<details>
<summary><h2>Configuration</h2></summary>

| Input | Action |
| --- | --- |
| `TZ` | Selects the container's time zone; defaults to `UTC`. |
| `APP_TAG` | Selects an image tag; defaults to `latest`. |
| `SHARE` | Binds the absolute host path for the root export. |
| `ARCHIVE` | Binds the absolute host path for the archive export. |
| `ALLOWED_IP` | Restricts the example exports to the client at this IP address. |
| `NFS_EXPORTS` | Defines the exports. Leave it empty to use a mounted `/etc/exports`. |

The example maps client writes to UID and GID `1000`. The root export uses `crossmnt` to make the archive reachable from `/`. The `insecure` export option allows clients to use unprivileged source ports.

</details>

---

## Installation & Usage

### Architecture & Format Support

| Architecture | Status |
| --- | :---: |
| `x86_64` | ✅ |
| `arm64` | ✅ |

### Release Scheme

Stable releases follow semantic versioning (`vX.Y.Z`). Manual releases promote verified `dev` changes to `main` (`major`, `minor`, or `patch`); scheduled Friday runs publish `patch` releases for eligible dependency or security updates on `main`. The `latest` image tag follows stable releases. See the [latest stable release](https://github.com/yrmuq/nfs-server-docker/releases/latest) and [all releases](https://github.com/yrmuq/nfs-server-docker/releases).

### Docker / Self-Hosting

Download [`docker-compose.yml`](docker-compose.yml) and [`.env.example`](.env.example) into the same directory. Copy `.env.example` to `.env` and replace the placeholders using the configuration table above.

```bash
cp .env.example .env
```

The example requires `privileged: true` to load the host modules and mount `/proc/fs/nfsd`. With `network_mode: host`, the server listens on the host's address. Only one kernel NFS server can run on that host.

```bash
docker compose pull
docker compose up -d
```

The same commands follow stable releases, including major updates, by default. Set `APP_TAG` in `.env` to pin a published version. Keep your `.env` and host directories in place.

| Container Path | Purpose |
| --- | --- |
| `/lib/modules` | Host kernel modules, read-only, so `modprobe` can load `nfs` and `nfsd`. |
| `/storage` | First export, `fsid=0`. The example bind-mounts `SHARE` here. |
| `/storage/archive` | Second export, `fsid=1`. The example bind-mounts `ARCHIVE` here. |

### Usage

The export paths must exist inside the container. On the client, create the mount point and open `/etc/fstab`:

```bash
sudo mkdir -p /mnt
sudo nano /etc/fstab
```

Add this line. Replace `SERVER` with the address of the machine that runs the container.

```text
SERVER:/ /mnt nfs4 vers=4.2,_netdev 0 0
```

Apply the table now:

```bash
sudo mount -a
```

`_netdev` waits for the network. Because the root export enables `crossmnt`, `/mnt/archive` is traversed automatically under `/mnt` (use `SERVER:/archive` instead if mounting only the archive share). After a reboot the client reads `/etc/fstab` and mounts the share again. No further mount command is required while the server is reachable.

---

## License & Attribution

The files in this repository are under `GPL-3.0-or-later`. See [LICENSE](https://github.com/yrmuq/nfs-server-docker/blob/main/LICENSE). The image installs `nfs-kernel-server` and `kmod` from Ubuntu 26.04; those packages are not vendored here.

| Component | Upstream | License | Integration Details |
| --- | --- | --- | --- |
| `nfs-utils` | [steved/nfs-utils](https://git.linux-nfs.org/?p=steved/nfs-utils.git) | `GPL-2.0-only` | `rpc.nfsd`, `rpc.mountd`, and `exportfs` installed via `nfs-kernel-server`. |
| `kmod` | [kmod-project/kmod](https://github.com/kmod-project/kmod) | `GPL-2.0-or-later` | `modprobe` in the image. |
