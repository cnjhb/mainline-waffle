#!/bin/bash
# Cold boot: verify fully automatic mobile data.
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
cd "$ROOT" || exit 1
run_sudo() {
  if [ -n "${SUDO_PASS:-}" ]; then
    printf '%s\n' "$SUDO_PASS" | sudo -S -p '' "$@"
  else
    sudo "$@"
  fi
}
T0=$(date +%s)
el() { echo $(( $(date +%s) - T0 )); }

timeout 20 python3 "$SCRIPT_DIR/tn2.py" 'sync; echo b > /proc/sysrq-trigger' 3 >/dev/null 2>&1
for i in $(seq 1 60); do [ -e /dev/ttyACM0 ] || break; sleep 0.5; done
for i in $(seq 1 700); do [ -c /dev/ttyACM0 ] && break; sleep 0.5; done
echo "ACM back at $(el)s"

IF=""
for i in $(seq 1 60); do
  IF=$(ip -o link | awk -F': ' '/6a:1e:2b:3c:4d:5e/{print $2}' | head -1)
  [ -n "$IF" ] && break
  sleep 1
done
echo "NCM iface=$IF at $(el)s"
if [ -n "$IF" ]; then
  run_sudo ip addr add 10.0.0.1/24 dev "$IF" 2>/dev/null
  run_sudo ip link set "$IF" up 2>/dev/null
fi
sleep 5
for i in $(seq 1 30); do
  timeout 12 python3 "$SCRIPT_DIR/tn2.py" 'echo UP' 5 2>&1 | grep -q UP && break
  sleep 2
done
echo "telnet up at $(el)s"

echo "=== waiting 100s ==="
sleep 100

echo "=== udev/modem ==="
timeout 30 python3 "$SCRIPT_DIR/tn2.py" 'echo udevd=$(pgrep -x udevd | wc -l); echo state=$(cat /sys/class/remoteproc/remoteproc0/state); dmesg | grep -iE "crash|fatal" | tail -3' 20
echo "=== mm/nm ==="
timeout 40 python3 "$SCRIPT_DIR/tn2.py" 'mmcli -L; nmcli device 2>&1 | grep -i qrtr; nmcli -t -f NAME con show --active 2>&1 | head -4' 25
echo "=== addr/route ==="
timeout 40 python3 "$SCRIPT_DIR/tn2.py" '/sbin/ip addr show qmapmux0.0 2>&1 | head -6; /sbin/ip route | head -6; /sbin/ip route get 223.5.5.5; cat /etc/resolv.conf | head -3' 25
echo "=== ping/wget ==="
timeout 60 python3 "$SCRIPT_DIR/tn2.py" 'ping -c 3 -W 2 223.5.5.5 2>&1; wget -q -T 20 -O /dev/null http://mirrors.ustc.edu.cn/alpine/; echo wget_rc=$?' 50
echo "done at $(el)s"
