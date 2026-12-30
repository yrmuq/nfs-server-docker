# Repository Map

- `Dockerfile` packages Ubuntu 26.04 `nfs-kernel-server` and `kmod` used by `entrypoint.sh` and verifies the SQLite package used by client tracking.
- `entrypoint.sh` prepares exports, loads the host NFS kernel modules, and supervises kernel threads, `rpc.mountd` and `nfsdcld`.
- `validate-exports.awk` checks export syntax during dry runs.
- `docker-compose.yml` and `.env.example` describe the host mounts, NFS exports, and deployment settings. Tests supply synthetic settings without reading local configuration.
- `.github/project.yml` declares the Docker profile, build inputs, test commands, and OCI variant for shared CI.
- `.github/workflows/` wires thin callers to `yrmuq/.github@main` for numbered development drafts, PR checks, Trivy, releases with Friday Ubuntu package checks, branch sync, and recovery. The development workflow can also verify an exact merge candidate.
- `packaging/image/smoke.sh` checks that Pebble is absent and verifies the OCI title and description, NFSv4.2 read/write access, `/etc/exports` handling, client tracking, competing servers, archive access and shutdown. `packaging/image/reclaim.py` checks a live client lock across restart. `packaging/image/dev.yml` isolates development storage on a dedicated test host.
- `tests/test_exports.sh` verifies `NFS_EXPORTS` parsing and validation.
- `packaging/image/probe.sh` checks a published image with a native loopback client for recovery decisions.
- `tests/test_runtime.sh` checks service ownership and shutdown with simulated state. `tests/test_compose.sh` checks effective stable and development settings.
- `docs/errors.md` documents `NFS001`–`NFS041` runtime errors and warnings.
- `renovate.json` inherits dependency schedules and update rules from the shared Renovate configuration.
