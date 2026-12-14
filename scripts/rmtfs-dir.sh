#!/bin/sh
# Restart rmtfs with the directory backend (OEM NV present) and reboot MPSS.
pkill -TERM -x rmtfs
sleep 3
pkill -9 -x rmtfs 2>/dev/null
echo stop > /sys/class/remoteproc/remoteproc0/state 2>/dev/null
sleep 2
mkdir -p /var/lib/rmtfs
rm -f /var/log/rmtfs2.log
nohup rmtfs -s -o /var/lib/rmtfs -v >>/var/log/rmtfs2.log 2>&1 &
sleep 20
echo "state=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)"
echo "=== storage opens ==="
grep -iE "nvbk|failed to open|open /boot|open /oem" /var/log/rmtfs2.log | tail -12
echo "=== card ==="
qmicli -d qrtr://0 --uim-get-card-status 2>&1 | sed -n '8,16p'
