#!/bin/bash
# Send one command over the phone's USB ACM console and capture the output.
#   ./ttycmd.sh 'command' [seconds]
#
# The phone-side shell runs on a raw tty with a line editor: characters must
# be typed slowly, and a shell left in PS2 ("> ") has to be killed with EOF.
CMD="${1:?usage: ttycmd.sh 'command' [seconds]}"
SECS="${2:-6}"
DEV="${TTYDEV:-/dev/ttyACM0}"
run_sudo() {
  if [ -n "${SUDO_PASS:-}" ]; then
    printf '%s\n' "$SUDO_PASS" | sudo -S -p '' "$@"
  else
    sudo "$@"
  fi
}

run_sudo bash -c '
  dev="$1"; cmd="$2"; secs="$3"
  exec 3<>"$dev" || exit 1
  printf "\003" >&3; sleep 0.3
  printf "\004" >&3; sleep 0.5
  printf "\004" >&3; sleep 0.8
  printf "\r" >&3;  sleep 0.4
  i=0; n=${#cmd}
  while [ $i -lt $n ]; do
    printf "%s" "${cmd:$i:1}" >&3
    sleep 0.02
    i=$((i+1))
  done
  printf "\r" >&3
  sleep 1
  timeout "$secs" cat <&3
  exec 3<&-
' _ "$DEV" "$CMD" "$SECS"
