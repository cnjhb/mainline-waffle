#!/bin/sh
# Try to make the modem initialize the USIM application from userspace.
pkill -9 -f /usr/sbin/ModemManager
sleep 1

echo "=== mode before ==="
qmicli -d qrtr://0 --dms-get-operating-mode 2>&1 | tail -2
qmicli -d qrtr://0 --dms-set-operating-mode=online 2>&1
sleep 3

echo "=== power off ==="
qmicli -d qrtr://0 --uim-sim-power-off=1 2>&1
sleep 2
echo "=== power on ==="
qmicli -d qrtr://0 --uim-sim-power-on=1 2>&1
sleep 6

echo "=== provisioning session ==="
qmicli -d qrtr://0 --uim-change-provisioning-session="session-type=primary-gw-provisioning,activate=yes,slot=1" 2>&1
sleep 6

echo "=== card after ==="
qmicli -d qrtr://0 --uim-get-card-status 2>&1 | sed -n '8,20p'
echo "=== reg after ==="
qmicli -d qrtr://0 --nas-get-serving-system 2>&1 | head -7
