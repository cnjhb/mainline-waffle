#!/usr/bin/env python3
import os, termios, tty, time, select, sys

dev = sys.argv[1] if len(sys.argv) > 1 else '/dev/ttyACM0'
cmd = sys.argv[2] if len(sys.argv) > 2 else 'echo HELLO'
fd = os.open(dev, os.O_RDWR | os.O_NOCTTY)
tty.setraw(fd)
termios.tcflush(fd, termios.TCIFLUSH)
os.write(fd, (cmd + '\r\n').encode())
time.sleep(0.8)
out = b''
wait = float(sys.argv[3]) if len(sys.argv) > 3 else 3.5
end = time.time() + wait
while time.time() < end:
    r, _, _ = select.select([fd], [], [], 0.3)
    if r:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            break
        if not chunk:
            break
        out += chunk
sys.stdout.write(out.decode('utf-8', 'replace'))
os.close(fd)
