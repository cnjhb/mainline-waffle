#!/bin/bash
# One full kernel iteration over USB NCM + kexec, no flashing and no reboots.
#
#   1. make sure ModemManager ignores the phone's ACM port (udev rule)
#   2. publish the new Image / initramfs through a local HTTP server
#   3. send "wget the kexec script; run it" over the serial console
#   4. require the gadget to disappear, then wait for the new kernel
#   5. re-apply the host IP and verify the new cmdline
#
# Usage: ./kexec-loop.sh [kernel-Image] [initramfs]
set -u
RDIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$RDIR/.." && pwd)
HTTP=/tmp/opencode/http
DEV=/dev/ttyACM0
RULE=/etc/udev/rules.d/99-waffle-acm.rules
run_sudo() {
    if [ -n "${SUDO_PASS:-}" ]; then
        printf '%s\n' "$SUDO_PASS" | sudo -S -p '' "$@"
    else
        sudo "$@"
    fi
}

KERNEL="${1:-$ROOT/artifacts/kernels/Image-nobuiltin-v5}"
INITRD="${2:-$ROOT/esp-waffle/initramfs.cpio.gz}"
DTB="${3:-}"

# 1) ModemManager must never probe our ACM console.
if ! run_sudo test -f "$RULE"; then
    printf 'SUBSYSTEM=="tty", SUBSYSTEMS=="usb", ATTRS{idVendor}=="1d6b", ATTRS{idProduct}=="0104", ENV{ID_MM_DEVICE_IGNORE}="1"\n' > /tmp/waffle-acm.rules
    run_sudo cp /tmp/waffle-acm.rules "$RULE"
    run_sudo udevadm control --reload-rules
fi
run_sudo udevadm trigger --action=change --sysname-match=ttyACM0 >/dev/null 2>&1 || true

# 2) publish payload
mkdir -p "$HTTP"
cp -f "$KERNEL" "$HTTP/Image"
cp -f "$INITRD" "$HTTP/initramfs.cpio.gz"
if [ -n "$DTB" ]; then cp -f "$DTB" "$HTTP/waffle.dtb"; fi
pkill -f 'http.server 8000' 2>/dev/null
sleep 1

usbif() { ip -o link | awk '/6a:1e:2b:3c:4d:5e/{sub(":","",$2); print $2; exit}'; }
configure_net() {
    local ifc
    ifc=$(usbif)
    [ -n "$ifc" ] || return 1
    run_sudo ip addr flush dev "$ifc" 2>/dev/null
    run_sudo ip addr add 10.0.0.1/24 dev "$ifc"
    run_sudo ip link set "$ifc" up
    return 0
}

# 3) wait for the running kernel's console, then ask for kexec
for i in $(seq 1 120); do
    [ -c "$DEV" ] && lsusb | grep -q '1d6b:0104' && break
    sleep 1
done
[ -c "$DEV" ] || { echo "FAIL: no serial console"; exit 1; }
configure_net || { echo "FAIL: no usb net interface"; exit 1; }

( cd "$HTTP" && nohup python3 -m http.server 8000 --bind 0.0.0.0 >/tmp/opencode/http.log 2>&1 & )
for i in $(seq 1 20); do
    curl -s -o /dev/null --max-time 1 http://10.0.0.1:8000/kexec.sh && break
    sleep 0.5
done
if ! curl -s -o /dev/null --max-time 1 http://10.0.0.1:8000/kexec.sh; then
    echo "FAIL: http server not reachable"; tail -3 /tmp/opencode/http.log; exit 1
fi

echo "=== sending kexec request ==="
"$RDIR/ttycmd.sh" 'wget -qO /tmp/k.sh http://10.0.0.1:8000/kexec.sh; sh /tmp/k.sh' 25 \
    > /tmp/opencode/kexec-send.log 2>&1
if ! grep -aq 'LOAD=0' /tmp/opencode/kexec-send.log; then
    echo "FAIL: kexec was not executed on the phone; serial log tail:"
    tail -5 /tmp/opencode/kexec-send.log | cat -v
    exit 1
fi
grep -a 'LOAD=' /tmp/opencode/kexec-send.log | tail -1

# 4) the gadget must go away, otherwise kexec -e did not take effect
echo "=== waiting for the new kernel ==="
gone=0
for i in $(seq 1 45); do
    if ! lsusb | grep -q '1d6b:0104'; then gone=1; echo "disconnected after ${i}s"; break; fi
    sleep 1
done
if [ "$gone" = 0 ]; then
    echo "FAIL: gadget never disconnected (kexec -e did not run)"
    exit 1
fi

new=0
for i in $(seq 1 240); do
    if lsusb | grep -q '1d6b:0104' && [ -c "$DEV" ]; then
        new=1; echo "new kernel enumerated after ${i}s"; break
    fi
    sleep 1
done
[ "$new" = 1 ] || { echo "FAIL: new kernel did not enumerate"; exit 1; }

# 5) verify
configure_net || echo "warning: usb network not up yet"
sleep 1
ping -c2 -W2 10.0.0.2 | tail -2
echo "=== new kernel identity ==="
"$RDIR/ttycmd.sh" 'cat /proc/cmdline; cat /proc/uptime' 6 2>&1 | grep -aE 'console=|^[0-9]+\.[0-9]+ ' | tail -3
