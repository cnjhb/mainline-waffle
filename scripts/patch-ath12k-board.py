#!/usr/bin/env python3
"""Patch the WCN7850 board-2.bin so it matches this OnePlus 12.

The WCN7850 firmware reports qmi-chip-id=2, qmi-board-id=255 on this board,
and the board entry that belongs to the OnePlus 12 hardware is labelled
subsystem-device=3378 (the OEM subsystem ID).  The phone's PCI config space
however reports subsystem 17cb:1107, because the bootloader never programs
the OEM subsystem ID, so ath12k's board-name lookup misses.

The board name is a plain ASCII string stored inside board-2.bin.  Both
strings have the same length, so we can rewrite the label in place without
touching any container length fields:

    subsystem-device=3378,qmi-chip-id=2,qmi-board-id=255
 -> subsystem-device=1107,qmi-chip-id=2,qmi-board-id=255

Usage: patch-ath12k-board.py <board-2.bin from linux-firmware> <output>

The pristine file used on 2026-12-11 was linux-firmware main:
    md5 6c2c995a44bf5207e18011b7e1692728
the patched output:
    md5 61b65e28274e57f45e4530568dea7a76
"""
import sys

OLD = b"subsystem-device=3378,qmi-chip-id=2,qmi-board-id=255"
NEW = b"subsystem-device=1107,qmi-chip-id=2,qmi-board-id=255"


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 1
    src, dst = sys.argv[1], sys.argv[2]
    data = open(src, "rb").read()
    count = data.count(OLD)
    if count != 1:
        print(f"expected exactly 1 occurrence, found {count}", file=sys.stderr)
        return 1
    out = data.replace(OLD, NEW)
    with open(dst, "wb") as f:
        f.write(out)
    print(f"wrote {dst} ({len(out)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
