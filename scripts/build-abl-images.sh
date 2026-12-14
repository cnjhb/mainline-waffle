#!/bin/bash
# Build ABL-bootable (GKI header v4) images for the waffle from the kernel repo.
# Mirrors ref-oneplus12/build/mkimages.sh but uses our already-built Image/DTB
# and the v19 initramfs (which mounts /dev/sde21 (f2fs) and switch_roots).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PARENT="$(cd "$ROOT/.." && pwd)"
KERNEL_DIR="${KERNEL_DIR:-$PARENT/waffle-kernel}"
OUT="$ROOT/artifacts/abl"
MK="${MK:-/home/joseph/droidspaces-kernel/work/mkbootimg/mkbootimg.py}"
IMG="$KERNEL_DIR/out/arch/arm64/boot/Image"
DTB="$KERNEL_DIR/out/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle.dtb"
INITRD="$ROOT/artifacts/initramfs/initramfs-v19.cpio.gz"
OSV="--os_version 17.0.0 --os_patch_level 2026-11"
CMDLINE="console=tty0 loglevel=7 kernel.panic=10 clk_ignore_unused pd_ignore_unused rdinit=/init"

[ -f "$IMG" ] || { echo "missing $IMG"; exit 1; }
[ -f "$DTB" ] || { echo "missing $DTB"; exit 1; }
[ -f "$INITRD" ] || { echo "missing $INITRD"; exit 1; }

rm -rf "$OUT"; mkdir -p "$OUT"

echo "== boot.img (kernel only) =="
python3 "$MK" --header_version 4 $OSV --kernel "$IMG" --cmdline "" -o "$OUT/boot.img"

echo "== init_boot.img (generic ramdisk) =="
python3 "$MK" --header_version 4 $OSV --ramdisk "$INITRD" -o "$OUT/init_boot.img"

echo "== vendor_boot.img (mainline DTB + cmdline + vendor ramdisk) =="
python3 "$MK" --header_version 4 --pagesize 4096 --base 0x0 --kernel_offset 0x8000 \
	--ramdisk_offset 0x1000000 --tags_offset 0x100 --dtb_offset 0x1f00000 \
	--dtb "$DTB" --vendor_ramdisk "$INITRD" \
	--vendor_cmdline "$CMDLINE" --vendor_boot "$OUT/vendor_boot.img"

echo "== dtbo.img (dummy overlay, applies nothing) =="
dtc -q -O dtb -@ -o "$OUT/dummy.dtbo" "$ROOT/scripts/dummy-dtbo.dtso"
python3 - "$OUT/dummy.dtbo" "$OUT/dtbo.img" <<'PY'
import struct, sys
src, dst = sys.argv[1], sys.argv[2]
blob = open(src, 'rb').read()
page = 4096
magic = 0xd7b7ab1e
hdr_size = 32
entry_size = 32
count = 1
entries_off = hdr_size
data_off = hdr_size + count * entry_size
data_off = (data_off + page - 1) // page * page
total = data_off + ((len(blob) + page - 1) // page * page)
hdr = struct.pack('<8I', magic, total, hdr_size, entry_size, count, entries_off, page, 0)
# id = qcom,board-id[0] = 8, rev = [1] = 0
ent = struct.pack('<8I', len(blob), data_off, 8, 0, 0, 0, 0, 0)
out = bytearray(total)
out[0:hdr_size] = hdr
out[entries_off:entries_off+entry_size] = ent
out[data_off:data_off+len(blob)] = blob
open(dst, 'wb').write(out)
print('dtbo.img: %d bytes, dtb %d bytes' % (total, len(blob)))
PY

echo "== done =="
ls -l "$OUT"
sha256sum "$OUT"/*.img | tee "$OUT/SHA256SUMS"
