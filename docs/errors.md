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
| `NFS013` | `ALLOWED_IP` is not a single IPv4 or IPv6 address. |
| `NFS014` | An export filesystem is unavailable or has the wrong configured ID. |
| `NFS015` | Failed to isolate `/etc/exports.d` when using `NFS_EXPORTS`. |
| `NFS016` | Failed to acquire the kernel NFS service lock. |
| `NFS017` | Host NFS threads or listeners are active, or their status is unreadable. |
| `NFS018` | Cannot prepare the client tracking and RPC directories. |
| `NFS019` | Cannot mount the RPC pipe filesystem for NFSv4 client tracking. |
| `NFS020` | The kernel cannot confirm exclusive NFSv4.2 support. |
| `NFS021` | Dry run found invalid export syntax or an unsupported option. |
| `NFS022` | Failed to stop `rpc.mountd` cleanly. |
| `NFS023` | Failed to revoke exports during shutdown. |
| `NFS024` | Failed to stop kernel NFS threads or verify zero remaining threads. |
| `NFS025` | Failed to stop `nfsdcld` cleanly. |
| `NFS026` | Failed to unmount the RPC pipe filesystem. |
| `NFS027` | Failed to unmount the kernel NFS control filesystem. |
| `NFS028` | Failed to unmount the temporary `/etc/exports.d` overlay. |
| `NFS029` | Failed to unmount the generated `/etc/exports`. |
| `NFS030` | Failed to remove the temporary export file. |
| `NFS031` | Failed to remove the readiness flag. |
| `NFS032` | Failed to create the readiness flag. |
| `NFS033` | The NFSv4 client tracking daemon stopped unexpectedly. |
| `NFS034` | The kernel reported that all NFS threads stopped. |
| `NFS035` | Warning. A mount under `/storage` other than the archive may also be shared through `crossmnt`. |
| `NFS036` | The kernel NFS thread count remains unreadable after retries. Confirm the host service owner before restarting. |
| `NFS037` | The shared directories are missing or did not respond within two seconds. |
| `NFS038` | The kernel NFS configuration no longer matches this container. Do not stop a potentially independent host service. |
| `NFS039` | The helpers, export table or client tracking database did not become ready in time. |
| `NFS040` | Invalid dry-run setting. Use 1 for a syntax check or 0 for service mode. |
| `NFS041` | Warning. An address was supplied in file mode. Only the export files determine which clients can connect. |
