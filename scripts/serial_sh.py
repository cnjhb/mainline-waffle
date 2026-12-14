#!/usr/bin/env python3
# Reliable serial command runner: replace the interactive shell with a plain
# non-interactive one (avoids ash line-editing escape sequences), run commands.
import os, termios, tty, time, select, sys

dev = '/dev/ttyACM0'
cmds = sys.argv[1:]
fd = os.open(dev, os.O_RDWR | os.O_NOCTTY)
tty.setraw(fd)
termios.tcflush(fd, termios.TCIFLUSH)
script = 'exec /bin/sh\n' + '\n'.join(cmds) + '\necho __DONE__\n'
os.write(fd, script.encode())
time.sleep(0.5)
out = b''
end = time.time() + 10
while time.time() < end:
    r, _, _ = select.select([fd], [], [], 0.3)
    if r:
        try:
            c = os.read(fd, 8192)
        except OSError:
            break
        if not c:
            break
        out += c
        if b'__DONE__' in out:
            break
sys.stdout.write(out.decode('utf-8', 'replace'))
os.close(fd)
