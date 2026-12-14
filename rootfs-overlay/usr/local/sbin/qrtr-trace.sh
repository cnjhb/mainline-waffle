#!/bin/sh
# Enable/disable QRTR name-service tracing.
#   qrtr-trace.sh on [output]   start a trace_pipe capture (default /var/log/qrtr.trace)
#   qrtr-trace.sh off           disable the qrtr tracepoints
#
# Useful when debugging QRTR/QMI service discovery (modem vs WCN7850).
TRACE=/sys/kernel/tracing

case "$1" in
on)
	if [ ! -d "$TRACE/events/qrtr" ]; then
		mkdir -p "$TRACE"
		mount -t tracefs tracefs "$TRACE" 2>/dev/null
	fi
	if [ ! -d "$TRACE/events/qrtr" ]; then
		echo "qrtr tracepoints not available" >&2
		exit 1
	fi
	echo 8192 > "$TRACE/buffer_size_kb" 2>/dev/null
	echo 1 > "$TRACE/events/qrtr/enable" 2>/dev/null
	OUT=${2:-/var/log/qrtr.trace}
	( cat "$TRACE/trace_pipe" > "$OUT" ) &
	echo "tracing qrtr -> $OUT (pid $!)"
	;;
off)
	echo 0 > "$TRACE/events/qrtr/enable" 2>/dev/null
	echo "qrtr tracing disabled"
	;;
*)
	echo "usage: $0 on [output] | off" >&2
	exit 1
	;;
esac
