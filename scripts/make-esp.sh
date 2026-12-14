#!/bin/bash
# Build a 100MB FAT32 ESP image from esp-waffle/ with a given kernel Image.
#   ./scripts/make-esp.sh <kernel-Image> <out.img> [options-string]
# Example:
#   ./scripts/make-esp.sh Image-nobuiltin-nonuma artifacts/images/esp-recovery5.img \
#       "earlycon=efifb console=tty0 console=ttyGS0,115200 ignore_loglevel loglevel=8 keep_bootcon panic=0"
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
SRC_DIR=${SRC_DIR:-"$ROOT/esp-waffle"}
KERNEL="${1:?usage: make-esp.sh <kernel-Image> <out.img> [kernel-options]}"
OUT="${2:?usage: make-esp.sh <kernel-Image> <out.img> [kernel-options]}"
OPTS="${3:-earlycon=efifb console=tty0 root=/dev/sda15 rootfstype=f2fs rootwait rw init=/sbin/init ignore_loglevel loglevel=8 panic=0}"
SIZE="${ESP_SIZE:-100M}"

MNT="${ESP_MNT:-/tmp/opencode/esp-mnt}"
run_sudo() {
    if [ -n "${SUDO_PASS:-}" ]; then
        printf '%s\n' "$SUDO_PASS" | sudo -S -p '' "$@"
    else
        sudo "$@"
    fi
}

rm -f "$OUT"
truncate -s "$SIZE" "$OUT"
mkfs.vfat -F 32 -n ESP "$OUT" >/dev/null 2>&1

mkdir -p "$MNT"
run_sudo mount -o "loop,rw,uid=$(id -u),gid=$(id -g),umask=022" "$OUT" "$MNT"
trap 'sync; run_sudo umount "$MNT" 2>/dev/null || true' EXIT

cp -r "$SRC_DIR/." "$MNT/"

# Overwrite kernel image.
cp "$KERNEL" "$MNT/Image"

# Rewrite boot options.
sed -i "s|^options .*|options $OPTS|" "$MNT/loader/entries/arch.conf"
cat "$MNT/loader/entries/arch.conf"

sync
run_sudo umount "$MNT"
trap - EXIT

echo "=== $OUT ==="
sha256sum "$OUT"
ls -lh "$OUT"
