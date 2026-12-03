# Repository Map

- `Dockerfile` packages Alpine's `nfs-utils` and the runtime libraries used by `entrypoint.sh`.
- `entrypoint.sh` prepares exports, loads the host NFS kernel modules, and manages the NFS daemons.
- `docker-compose.yml` and `.env.example` describe the host mounts, NFS exports, and deployment settings.
- `.github/workflows/` orchestrates container checks, Trivy, registry publication, branch synchronization, and releases.
- `packaging/image/` builds and verifies the OCI image for each architecture and publishes the scanned digests.
- `packaging/release/` handles release versions, GitHub releases, and branch synchronization.
- `packaging/ci/` handles dependency checks, Alpine security updates, and vulnerability reports.
- `tests/` verifies export parsing and release note formatting.
