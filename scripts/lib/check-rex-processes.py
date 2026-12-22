"""Reject processes from before the current Rex server, without logging environ."""

import os
import sys
import time
from datetime import datetime
from pathlib import Path


def check_ancestors(proc, comm, ppid, blocks):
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
        if not blocks.isdisjoint(env):
            sys.exit(f"{error}: ancestor {ppid} in a recorded block")
        return
    sys.exit(f"{error}: ancestor depth limit exceeded")


# pi replaces its argv with its title. Restored shells inherit the same block ID,
# so the environment alone does not distinguish them from surviving processes.
agents = Path(sys.argv[1])
started = datetime.fromisoformat(sys.argv[2].replace("Z", "+00:00"))
if started.tzinfo is None:
    sys.exit("missing time zone in Rex start time")
candidate, root_child, root_block = sys.argv[3:]
root_visible = False
blocks = set()
pids = set()
for role in agents.iterdir():
    blocks.add(b"REX_BLOCK=" + (role / "block").read_bytes().strip())
    pid = role / "launched/pid"
    if pid.exists():
        pids.add(int(pid.read_text()))

# /proc/stat btime loses the fractional second, which can make a shell restored
# immediately after startup look older than Rex. Use the boot clock instead.
boot = time.time() - time.clock_gettime(time.CLOCK_BOOTTIME)
ticks = os.sysconf("SC_CLK_TCK")
cutoff = int(started.timestamp())
for proc in Path("/proc").iterdir():
    if not proc.name.isdecimal():
        continue
    try:
        # comm can contain spaces and ')'. Field 22 is starttime in clock ticks.
        head, tail = (proc / "stat").read_bytes().rsplit(b")", 1)
        fields = tail.split()
        if fields[0] == b"Z":
            continue
        if boot + int(fields[19]) / ticks >= cutoff:
            # A PID namespace may hide every old process. Require a positive
            # witness from the host before treating the scan as complete.
            if proc.name == root_child:
                env = (proc / "environ").read_bytes().split(b"\0")
                root_visible = os.fsencode("REX_BLOCK=" + root_block) in env
            if proc.name == candidate:
                print(candidate)
            continue
        if int(proc.name) in pids:
            sys.exit(f"recorded PID {proc.name} predates Rex")
        try:
            env = (proc / "environ").read_bytes().split(b"\0")
        except PermissionError:
            # Non-dumpable processes may have root-owned proc files.
            status = (proc / "status").read_bytes().splitlines()
            uid = next(line.split()[1] for line in status if line.startswith(b"Uid:"))
            if int(uid) == os.getuid() and proc.name != "1":
                comm = head.split(b"(", 1)[1]
                check_ancestors(proc, comm, int(fields[1]), blocks)
            continue
        if not blocks.isdisjoint(env):
            sys.exit(f"process {proc.name} in a recorded block predates Rex")
    except (FileNotFoundError, ProcessLookupError):
        # Only ignore a process that really disappeared during enumeration.
        if proc.exists():
            raise

if not root_visible:
    sys.exit("cannot inspect host processes: restored root child not verified")
