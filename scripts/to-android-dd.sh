#!/bin/bash
# Wait for the phone (Linux ttyACM0 or fastboot), then write the Android boot
# image to boot_a and reboot into Android. Uses dd on Linux (no fastboot) if
# possible.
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

echo "waiting for phone..."
for i in $(seq 1 700); do
  [ -c /dev/ttyACM0 ] && { echo "ttyACM0 at $(el)s"; break; }
  timeout 2 fastboot devices 2>/dev/null | grep -q . && { echo "fastboot at $(el)s"; break; }
  sleep 0.5
done

if timeout 3 fastboot devices 2>/dev/null | grep -q .; then
  echo "=== fastboot path ==="
  fastboot flash boot_a artifacts/dl/out/boot.img 2>&1 | tail -2
  fastboot --set-active=a 2>&1 | tail -1
  fastboot reboot 2>&1 | tail -1
else
  echo "=== Linux dd path ==="
  IF=$(ip -o link | awk -F': ' '/6a:1e:2b:3c:4d:5e/{print $2}' | head -1)
  echo "IF=$IF"
  if [ -n "$IF" ]; then
    run_sudo ip addr add 10.0.0.1/24 dev "$IF" 2>/dev/null
    run_sudo ip link set "$IF" up 2>/dev/null
  fi
  sleep 4
  for i in $(seq 1 40); do
    timeout 12 python3 "$SCRIPT_DIR/tn2.py" 'echo UP' 5 2>&1 | grep -q UP && { echo "telnet at $(el)s"; break; }
    sleep 2
  done
  echo "--- download boot.img ---"
  timeout 160 python3 "$SCRIPT_DIR/tn2.py" 'cd /tmp; rm -f boot-android.img; wget -q -O boot-android.img http://10.0.0.1:8000/boot-android.img; echo rc=$?; md5sum boot-android.img; ls -l boot-android.img; readlink -f /dev/disk/by-partlabel/boot_a' 130
  echo "--- write boot_a ---"
  timeout 180 python3 "$SCRIPT_DIR/tn2.py" 'dd if=/tmp/boot-android.img of=/dev/disk/by-partlabel/boot_a bs=1M 2>&1 | tail -2; sync; echo write_rc=$?; md5sum /dev/disk/by-partlabel/boot_a' 150
  echo "--- reboot ---"
  timeout 20 python3 "$SCRIPT_DIR/tn2.py" 'sync; sleep 1; echo b > /proc/sysrq-trigger' 5 >/dev/null 2>&1
fi

echo "--- waiting for Android adb ---"
for i in $(seq 1 150); do
  adb devices 2>/dev/null | grep -q 'device$' && { echo "adb online at $(el)s"; break; }
  sleep 2
done
adb devices
