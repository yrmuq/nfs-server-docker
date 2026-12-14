| Code | Meaning / Cause |
| --- | --- |
| `NFS001` | `NFS_EXPORTS` could not be parsed. |
| `NFS002` | `NFS_EXPORTS` is empty, whitespace-only, or contains only comments. |
| `NFS003` | Failed to create a temporary exports file in `/run`. |
| `NFS004` | Failed to write the parsed export list to the temporary file in `/run`. |
| `NFS005` | Failed to bind-mount the generated export list over `/etc/exports`. |
| `NFS006` | `NFS_EXPORTS` is unset and `/etc/exports` is missing, empty, or contains no active exports. |
| `NFS007` | Failed to load the host `nfs` kernel module via `modprobe`. |
| `NFS008` | Failed to load the host `nfsd` kernel module via `modprobe`. |
| `NFS009` | Failed to mount the kernel `nfsd` filesystem on `/proc/fs/nfsd`. |
| `NFS010` | `rpc.nfsd` failed to start the kernel NFSv4.2 server on TCP port 2049. |
| `NFS011` | `exportfs -r` failed to apply `/etc/exports`. |
| `NFS012` | `rpc.mountd` stopped unexpectedly while the container was running. |
