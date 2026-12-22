"""Reject processes from before the current Rex server, without logging environ."""

import os
import sys
import time
from pathlib import Path


def check_ancestors(proc, comm, ppid, block_env):
    error = f"cannot read environ for process {proc.name} ({comm!r})"
    # A container entrypoint and its services can have controlling terminals.
    # Stop at init or the first ancestor whose block membership we can inspect.
    for _ in range(64):
        if ppid == 1:
            return
        parent = proc.parent / str(ppid)
        try:
            stat = (parent / "stat").read_bytes().rsplit(b")", 1)[1].split()
            try:
                env = (parent / "environ").read_bytes().split(b"\0")
            except PermissionError:
                ppid = int(stat[1])
                continue
        except (OSError, IndexError, ValueError):
            sys.exit(f"{error}: cannot inspect ancestor {ppid}")
        if block_env in env:
            sys.exit(f"{error}: ancestor {ppid} in a recorded block")
        return
    sys.exit(f"{error}: ancestor depth limit exceeded")


def start_ticks(proc):
    # comm can contain spaces and ')'. Field 22 is starttime in clock ticks.
    tail = (proc / "stat").read_bytes().rsplit(b")", 1)[1]
    return int(tail.split()[19])


def launch_alive(launch):
    pid_file = launch / "pid"
    pid = int(pid_file.read_text())
    if pid <= 0:
        sys.exit("invalid launch PID")
    try:
        ticks = start_ticks(Path("/proc") / str(pid))
    except (FileNotFoundError, ProcessLookupError):
        return False
    try:
        return ticks == int((launch / "starttime").read_text())
    except FileNotFoundError:
        # A legacy worker must have started before its launcher wrote the PID.
        boot = time.time() - time.clock_gettime(time.CLOCK_BOOTTIME)
        return boot + ticks / os.sysconf("SC_CLK_TCK") <= pid_file.stat().st_mtime


# Never infer a dead worker from a private PID namespace. Rex's reported
# started_at can even be later than the launch of a restored shell.
server = Path("/proc") / str(int(sys.argv[1]))
try:
    if (server / "comm").read_bytes().strip() != b"rex" and Path(os.readlink(server / "exe")).name != "rex":
        sys.exit("cannot inspect host processes: not the Rex server")
    cutoff = start_ticks(server)
except OSError:
    sys.exit("cannot inspect host processes: Rex server not visible")

if len(sys.argv) == 2:
    sys.exit(0)
if len(sys.argv) == 3:
    print("alive" if launch_alive(Path(sys.argv[2])) else "stopped")
    sys.exit(0)

shell, block = sys.argv[2:]
shell_visible = False
block_env = os.fsencode("REX_BLOCK=" + block)
for proc in Path("/proc").iterdir():
    if not proc.name.isdecimal():
        continue
    try:
        # comm can contain spaces and ')'. Field 22 is starttime in clock ticks.
        head, tail = (proc / "stat").read_bytes().rsplit(b")", 1)
        fields = tail.split()
        if fields[0] == b"Z":
            continue
        if int(fields[19]) >= cutoff:
            # A PID namespace may hide every old process. Require a positive
            # witness from the host before treating the scan as complete.
            if proc.name == shell:
                env = (proc / "environ").read_bytes().split(b"\0")
                shell_visible = block_env in env
            continue
        try:
            env = (proc / "environ").read_bytes().split(b"\0")
        except PermissionError:
            # Non-dumpable processes may have root-owned proc files.
            status = (proc / "status").read_bytes().splitlines()
            uid = next(line.split()[1] for line in status if line.startswith(b"Uid:"))
            if int(uid) == os.getuid() and proc.name != "1":
                comm = head.split(b"(", 1)[1]
                check_ancestors(proc, comm, int(fields[1]), block_env)
            continue
        if block_env in env:
            sys.exit(f"process {proc.name} in a recorded block predates Rex")
    except (FileNotFoundError, ProcessLookupError):
        # Only ignore a process that really disappeared during enumeration.
        if proc.exists():
            raise

if not shell_visible:
    sys.exit("cannot inspect host processes: worker shell not verified")
