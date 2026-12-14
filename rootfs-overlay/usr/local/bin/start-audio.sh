#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/1000
rm -rf /run/user/1000/pulse /run/user/1000/pipewire-0 /run/user/1000/pipewire-0.lock 2>/dev/null
nohup pipewire >/tmp/pipewire.log 2>&1 &
sleep 1
nohup wireplumber >/tmp/wireplumber.log 2>&1 &
nohup pipewire-pulse >/tmp/pulse.log 2>&1 &
