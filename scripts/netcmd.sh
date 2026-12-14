#!/bin/bash
# Run one command on the phone through the HTTP poller (init v12) and print
# its output.  Requires the phone to be running an initramfs with the poller.
#   ./netcmd.sh 'command' [seconds]
set -u
RDIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$RDIR/.." && pwd)
HTTP=/tmp/opencode/http
OUT=/tmp/opencode/net-out.log
CMD="${1:?usage: netcmd.sh 'command' [seconds]}"
SECS="${2:-12}"
run_sudo() {
    if [ -n "${SUDO_PASS:-}" ]; then
        printf '%s\n' "$SUDO_PASS" | sudo -S -p '' "$@"
    else
        sudo "$@"
    fi
}

IF=$(ip -o link | awk '/6a:1e:2b:3c:4d:5e/{sub(":","",$2); print $2; exit}')
[ -n "$IF" ] || { echo "no USB network interface"; exit 1; }
run_sudo ip addr flush dev "$IF" 2>/dev/null
run_sudo ip addr add 10.0.0.1/24 dev "$IF"
run_sudo ip link set "$IF" up

mkdir -p "$HTTP"
printf '%s\n' "$CMD" > "$HTTP/cmd.sh"
rm -f "$OUT"

timeout "$((SECS + 5))" python3 "$RDIR/tcp-recv.py" "$OUT" &
LP=$!
sleep 0.7
date +%s%N > "$HTTP/seq"
wait $LP 2>/dev/null
cat "$OUT" 2>/dev/null
