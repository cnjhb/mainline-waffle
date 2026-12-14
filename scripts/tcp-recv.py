#!/usr/bin/env python3
"""Listen once on TCP 9999 and dump the received bytes into argv[1]."""
import socket
import sys

out = sys.argv[1]
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("0.0.0.0", 9999))
s.listen(1)
s.settimeout(30)
try:
    conn, _ = s.accept()
except socket.timeout:
    open(out, "wb").write(b"<no connection>")
    sys.exit(0)
conn.settimeout(5)
data = b""
while True:
    try:
        chunk = conn.recv(65536)
    except socket.timeout:
        break
    if not chunk:
        break
    data += chunk
open(out, "wb").write(data)
