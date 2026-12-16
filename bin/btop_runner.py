#!/usr/bin/env python3
"""Pass terminal input to btop, mapping Artemis footswitches to quit."""
import fcntl
import os
import pty
import select
import signal
import struct
import sys
import termios
import time
import tty

SWITCHES = tuple(b'\x1b[' + key + b'~' for key in (b'25', b'26', b'28', b'29', b'31'))


def main():
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        os.execvp('btop', ['btop'])
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    pid, master = pty.fork()
    if pid == 0:
        os.execvp('btop', ['btop'])

    def resize(*_):
        try:
            size = fcntl.ioctl(fd, termios.TIOCGWINSZ, bytes(8))
            fcntl.ioctl(master, termios.TIOCSWINSZ, size)
        except OSError:
            pass

    previous = signal.signal(signal.SIGWINCH, resize)
    pending = b''
    deadline = None
    status = None
    try:
        resize()
        tty.setraw(fd)
        while True:
            timeout = max(0, deadline - time.monotonic()) if deadline else None
            ready, _, _ = select.select([fd, master], [], [], timeout)
            if master in ready:
                try:
                    data = os.read(master, 65536)
                except OSError:
                    break
                if not data:
                    break
                os.write(sys.stdout.fileno(), data)
            if fd in ready:
                data = os.read(fd, 4096)
                if not data:
                    break
                pending += data
                while pending:
                    if any(pending.startswith(key) for key in SWITCHES):
                        key = next(key for key in SWITCHES if pending.startswith(key))
                        os.write(master, b'q')
                        pending = pending[len(key):]
                    elif any(key.startswith(pending) for key in SWITCHES):
                        break
                    else:
                        os.write(master, pending[:1])
                        pending = pending[1:]
                deadline = time.monotonic() + 0.3 if pending else None
            if deadline and time.monotonic() >= deadline:
                os.write(master, pending)
                pending = b''
                deadline = None
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)
        signal.signal(signal.SIGWINCH, previous)
        os.close(master)
        _, status = os.waitpid(pid, 0)
    return os.waitstatus_to_exitcode(status)


if __name__ == '__main__':
    sys.exit(main())
