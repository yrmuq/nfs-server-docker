## Required Behavior

- Use the host kernel NFS server so the image can serve NFSv4.2 over TCP 2049 without running a separate userspace NFS server or requiring rpcbind.
- When NFS_EXPORTS is set, serve only its export list and leave any user-mounted /etc/exports intact. When NFS_EXPORTS is empty, load the mounted export list.
