#!/usr/bin/env python3
"""Run a command in a pseudo-terminal and feed it keystrokes from a FIFO.

    pty-driver.py <fifo> <output-log> -- <command> [args...]

Commands, one per line on the FIFO:
    type <text>    write the text, then wait 300 ms (so the TUI settles)
    key enter|esc|down|up|ctrl-c
    quit           SIGTERM the child

Everything the child prints goes to <output-log> (raw, with escape codes).
The driver exits when the child exits. Used by tests/hooks.sh to drive an
interactive Claude Code session without touching the user's focus.
"""
import fcntl
import os
import pty
import select
import signal
import struct
import sys
import termios
import time

KEYS = {"enter": b"\r", "esc": b"\x1b", "down": b"\x1b[B", "up": b"\x1b[A", "ctrl-c": b"\x03"}


def main():
    args = sys.argv[1:]
    fifo, log = args[0], args[1]
    cmd = args[args.index("--") + 1:]
    env = dict(os.environ, TERM="xterm-256color", COLUMNS="120", LINES="40")

    pid, fd = pty.fork()
    if pid == 0:
        os.execvpe(cmd[0], cmd, env)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))

    # O_RDWR keeps the FIFO open even when no writer is connected, so reads
    # never return EOF between two commands.
    ffd = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
    out = open(log, "ab", buffering=0)
    pending = b""
    alive = True
    while alive:
        r, _, _ = select.select([fd, ffd], [], [], 0.2)
        if fd in r:
            try:
                data = os.read(fd, 65536)
            except OSError:
                data = b""
            if not data:
                break
            out.write(data)
        if ffd in r:
            pending += os.read(ffd, 65536)
            while b"\n" in pending:
                line, pending = pending.split(b"\n", 1)
                line = line.decode(errors="replace")
                if line.startswith("type "):
                    os.write(fd, line[5:].encode())
                    time.sleep(0.3)
                elif line.startswith("key "):
                    os.write(fd, KEYS.get(line[4:].strip(), b""))
                elif line.strip() == "quit":
                    os.kill(pid, signal.SIGTERM)
        wpid, _ = os.waitpid(pid, os.WNOHANG)
        if wpid == pid:
            alive = False
    # drain whatever is left
    try:
        while True:
            r, _, _ = select.select([fd], [], [], 0.2)
            if fd not in r:
                break
            data = os.read(fd, 65536)
            if not data:
                break
            out.write(data)
    except OSError:
        pass
    os.close(fd)


if __name__ == "__main__":
    main()
