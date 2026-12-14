#!/usr/bin/env python3
# Robust one-shot telnet runner for the phone's busybox telnetd.
#   ./tn2.py 'command' [timeout_seconds]
# Turns terminal echo off before sending, so the end marker is not echoed back
# and we can reliably wait for the command to actually finish.
import socket, sys, time, os, re
import select

host = os.environ.get('HOST', '10.0.0.2')
port = int(os.environ.get('PORT', '23'))
cmd = sys.argv[1] if len(sys.argv) > 1 else 'echo HELLO'
total = float(sys.argv[2]) if len(sys.argv) > 2 else 12.0

IAC, DONT, DO, WONT, WILL, SB, SE = 255, 254, 253, 252, 251, 250, 240
MARK = '__OPENDONE__'


def pump(s, dur, needle=None):
    buf = bytearray()
    end = time.time() + dur
    while time.time() < end:
        r, _, _ = select.select([s], [], [], 0.2)
        if not r:
            continue
        try:
            chunk = s.recv(65536)
        except (socket.timeout, BlockingIOError):
            continue
        except OSError:
            break
        if not chunk:
            break
        i = 0
        while i < len(chunk):
            b = chunk[i]
            if b == IAC and i + 1 < len(chunk):
                verb = chunk[i + 1]
                if verb == SB:
                    j = i + 2
                    while j + 1 < len(chunk) and not (chunk[j] == IAC and chunk[j + 1] == SE):
                        j += 1
                    i = j + 2
                    continue
                if verb in (DO, DONT) and i + 2 < len(chunk):
                    s.sendall(bytes([IAC, WONT, chunk[i + 2]]))
                    i += 3
                    continue
                if verb in (WILL, WONT) and i + 2 < len(chunk):
                    s.sendall(bytes([IAC, DONT, chunk[i + 2]]))
                    i += 3
                    continue
                i += 2
                continue
            buf.append(b)
            i += 1
        if needle and needle in bytes(buf):
            break
    return bytes(buf)


def clean(raw):
    text = raw.decode('utf-8', 'replace').replace('\r', '')
    text = re.sub(r'\x1b\[[0-9;?]*[A-Za-z]', '', text)
    text = re.sub(r'\x1b\][^\x07]*\x07', '', text)
    return text


s = socket.create_connection((host, port), timeout=5)
s.setblocking(True)
pump(s, 2.0, needle=b'# ')
# No echo means the end marker can only come from the command's own output.
s.sendall(b'stty -echo 2>/dev/null\n')
pump(s, 0.4)
s.sendall((cmd + '; echo ' + MARK + '\n').encode())
raw = pump(s, total, needle=MARK.encode())
s.close()

text = clean(raw)
lines = text.split('\n')
out = []
for ln in lines:
    if ln.strip() in ('', cmd.strip(), MARK):
        continue
    out.append(ln.rstrip())
print('\n'.join(out))
