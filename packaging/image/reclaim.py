# SPDX-License-Identifier: GPL-3.0-or-later
"""Verify an NFSv4 write lock on the backing filesystem across a server restart."""
import fcntl
import os
from pathlib import Path
import subprocess
import sys
import time


def expect_lock(local, held):
    try:
        fcntl.lockf(local, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        if not held:
            raise RuntimeError("Server lock was not released") from None
    else:
        fcntl.lockf(local, fcntl.LOCK_UN)
        if held:
            raise RuntimeError("NFS client lock missing on the backing file")


def check(root, server):
    backing = root / "share" / "reclaim"
    # Open locally first to prevent a client-only write delegation.
    with backing.open("x+b", buffering=0) as local:
        backing.chmod(0o666)
        with (root / "client" / "reclaim").open("r+b", buffering=0) as remote:
            fcntl.lockf(remote, fcntl.LOCK_EX | fcntl.LOCK_NB)
            expect_lock(local, True)
            subprocess.run(["docker", "stop", server], check=True, timeout=25)
            if subprocess.check_output(["docker", "inspect", "-f", "{{.State.ExitCode}}", server]).strip() != b"0":
                raise RuntimeError("Server failed to stop while a client was connected")
            expect_lock(local, False)
            subprocess.run(["docker", "start", server], check=True, timeout=10)
            deadline = time.monotonic() + 10
            while subprocess.call(["docker", "exec", server, "/usr/local/bin/entrypoint.sh", "--healthcheck"]):
                if time.monotonic() >= deadline:
                    raise RuntimeError("Server did not return within the recovery window")
                time.sleep(0.2)
            # A synchronous operation forces client recovery on the original descriptor.
            remote.write(b"after restart")
            os.fsync(remote)
            expect_lock(local, True)
            if local.read() != b"after restart":
                raise RuntimeError("Write after restart missing on backing file")
            fcntl.lockf(remote, fcntl.LOCK_UN)
        expect_lock(local, False)


if __name__ == "__main__":
    check(Path(sys.argv[1]), sys.argv[2])
