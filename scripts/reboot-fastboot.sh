#!/bin/sh
# Reboot from Linux into ABL fastboot via the misc bootloader_message.
#
# Android's "reboot bootloader" works by writing "bootonce-bootloader" into
# the command field of the misc partition; ABL checks it before boot_a and
# enters fastboot.  This bypasses Mu UEFI, so it does not trigger the
# ArmCpuDxe warm-reset assert.
#
#   reboot-fastboot.sh            # set the command and reboot
#   reboot-fastboot.sh --restore FILE
#                                 # restore a 4 KiB misc header backup
#
# A 4 KiB backup is written to /tmp/misc.header.<epoch> before the change.
set -e

# 2026-12-12 brick follow-up: OPPO ABL ignores misc bootonce-bootloader on
# this device (it uses GPT attribute bits for slot state), so this path does
# not enter fastboot and was involved in the brick.  Refuse unless explicitly
# forced for historical debugging.
if [ "${WAFFLE_ALLOW_UNSAFE_REBOOT_FASTBOOT:-0}" != "1" ]; then
    echo "REFUSING: do not use reboot-fastboot.sh on waffle." >&2
    echo "Enter fastboot from Android ('adb reboot bootloader') or Volume Down + Power." >&2
    echo "See docs/brick-analysis-2026-12-12.md and docs/status-2026-12-14-storage.md." >&2
    exit 1
fi

MISC=""
for p in misc misc_a; do
	if [ -b "/dev/disk/by-partlabel/$p" ]; then
		MISC="/dev/disk/by-partlabel/$p"
		break
	fi
done
[ -n "$MISC" ] || { echo "no misc/misc_a partition" >&2; exit 1; }

if [ "$1" = "--restore" ]; then
	[ -n "$2" ] || { echo "usage: $0 --restore FILE" >&2; exit 1; }
	dd if="$2" of="$MISC" bs=4096 count=1 conv=notrunc
	sync
	echo "restored $MISC from $2"
	exit 0
fi

BAK="/tmp/misc.header.$(date +%s)"
dd if="$MISC" of="$BAK" bs=4096 count=1

# bootloader_message: command[32] at offset 0.  Zero the field first so a
# stale "boot-recovery" cannot confuse ABL, then write the command.
dd if=/dev/zero of="$MISC" bs=32 count=1 conv=notrunc
printf 'bootonce-bootloader' | dd of="$MISC" bs=1 seek=0 conv=notrunc
sync

echo "misc command set (backup: $BAK)"
echo "rebooting to fastboot..."
reboot
