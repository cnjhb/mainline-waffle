#!/bin/sh
# Select the physical output of the Secondary MI2S / TFA9874 pair.
#
#   earpiece : top TFA9874 (i2c 0x34, channel 0 / LEFT, the earpiece unit)
#              only; the bottom amp (0x35) is powered down.
#   speaker  : both TFA9874 amps, normal stereo speaker pair.
#   toggle   : flip between the two (useful from a desktop launcher).
#
# The earpiece is the same physical speaker as the top stereo channel on
# the OnePlus 12; there is no separate WCD9395 EAR connection on this
# board (see docs/status-2026-12-12-earpiece.md).
LOG=/var/log/audio-route.log
if ! ( : >>"$LOG" ) 2>/dev/null; then
	LOG=/tmp/audio-route-$(id -u).log
fi
exec >>"$LOG" 2>&1
echo "=== audio-route $* at $(cat /proc/uptime) ==="

CARD=${CARD:-0}
VOL_EARPIECE=${VOL_EARPIECE:-30%}
VOL_SPEAKER=${VOL_SPEAKER:-50%}

case "$1" in
earpiece)
	amixer -c "$CARD" cset "name=Bottom Speaker Amp Enable" off || exit 1
	amixer -c "$CARD" sset \
		"stream1.vol_ctrl1 MultiMedia2 Playback Volu" "$VOL_EARPIECE"
	;;
speaker)
	amixer -c "$CARD" cset "name=Bottom Speaker Amp Enable" on || exit 1
	amixer -c "$CARD" sset \
		"stream1.vol_ctrl1 MultiMedia2 Playback Volu" "$VOL_SPEAKER"
	;;
toggle)
	state=$(amixer -c "$CARD" cget "name=Bottom Speaker Amp Enable" |
		sed -n 's/^ *: values=//p')
	if [ "$state" = "on" ]; then
		exec "$0" earpiece
	else
		exec "$0" speaker
	fi
	;;
*)
	echo "usage: $0 earpiece|speaker|toggle" >&2
	exit 1
	;;
esac
