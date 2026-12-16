# Repository Map

- `Dockerfile` packages Ubuntu 26.04 `nfs-kernel-server` and `kmod` used by `entrypoint.sh`.
- `entrypoint.sh` prepares exports, loads the host NFS kernel modules, and manages the NFS daemons.
- `docker-compose.yml` and `.env.example` describe the host mounts, NFS exports, and deployment settings.
- `.github/project.yml` declares the Docker profile, build inputs, test commands, and OCI variant for shared CI.
- `.github/workflows/` wires thin callers to `yrmuq/.github@main` for dev builds, PR checks, Trivy, releases, branch sync, and recovery.
- `packaging/image/smoke.sh` verifies the OCI title and description, NFSv4.2 read/write access, `/etc/exports` handling, and clean shutdown.
- `tests/test_exports.sh` verifies `NFS_EXPORTS` parsing and validation.
- `docs/errors.md` documents `NFS001`–`NFS012` runtime error codes.
