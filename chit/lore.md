## Required Behavior

- Use the host kernel NFS server so the image can serve NFSv4.2 over TCP 2049 without running a separate userspace NFS server or requiring rpcbind.
- When NFS_EXPORTS is set, serve only its export list and leave any user-mounted /etc/exports intact. When NFS_EXPORTS is empty, load the mounted export list.
- Refuse to take over an active host NFS server because stopping shared kernel threads would disconnect unrelated clients.
- Keep the 10-second grace period and the example export options, including async and crossmnt, to preserve the intended performance and archive access.

## External Compatibility Constraints

- Require Ubuntu's USN-9927-1 SQLite fix in the client tracking image. Recheck the version floor when changing the Ubuntu release.
