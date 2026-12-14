#!/usr/bin/env python3
# Minimal telnet client for the phone's busybox telnetd.
#   ./tn.py 'command'            -> run one command, print its output
#   HOST=10.0.0.2 PORT=23
import socket, sys, time, os, re

host = os.environ.get('HOST', '10.0.0.2')
port = int(os.environ.get('PORT', '23'))
cmd = sys.argv[1] if len(sys.argv) > 1 else 'echo HELLO'

IAC, DONT, DO, WONT, WILL, SB, SE = 255, 254, 253, 252, 251, 250, 240

s = socket.create_connection((host, port), timeout=5)
s.settimeout(0.4)


def pump(dur, needle=None, sink=None):
    """Read for dur seconds, answer IAC, return cleaned bytes."""
    buf = bytearray()
    end = time.time() + dur
    while time.time() < end:
        try:
            chunk = s.recv(65536)
        except socket.timeout:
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
                    # skip until IAC SE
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


# Drain the banner / negotiation, then run the command.
pump(0.4)
s.sendall(b'\r\n')
pump(0.4)
marker = '__DONE_%d__' % int(time.time())
line = ('stty -echo 2>/dev/null; ( %s ) 2>&1; echo %s\r\n' % (cmd, marker)).encode()
s.sendall(line)
data = pump(20.0, needle=marker.encode())
s.close()

text = data.decode('utf-8', 'replace').replace('\r', '')
# strip ANSI CSI / OSC
text = re.sub(r'\x1b\[[0-9;?]*[A-Za-z]', '', text)
text = re.sub(r'\x1b\][^\x07]*\x07', '', text)
lines = text.split('\n')
# drop the echoed command line and prompt noise
out = []
for ln in lines:
    if marker in ln:
        continue
    if ln.strip() == '':
        continue
    if ln.lstrip().startswith('~ #') and cmd.split(';')[0].strip() in ln:
        continue
    out.append(ln)
print('\n'.join(out))
