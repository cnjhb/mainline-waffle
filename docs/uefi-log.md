# Mu UEFI debug log on the ESP (`\log.txt`)

Status: **enabled** (2026-12-12).  The Mu image is built as DEBUG and
carries `LogToFileDxe`, which persists the framebuffer debug output to
`\log.txt` on the ESP.  The log survives the UEFI exception/hang and can be
read from Linux afterwards.

## How it works

1. `FrameBufferSerialPortLib` mirrors every `SerialPortWrite()` (the
   framebuffer debug console) into the reserved `Log_Buffer` memory map
   entry at physical `0xA7605000` (32 KiB, see `MemoryMapLib.c`).
2. `LogToFileDxe` (`../uefi-waffle/Platforms/OnePlus/wafflePkg/Drivers/LogToFileDxe/`)
   finds the FAT volume that holds `\EFI\systemd\systemd-bootaa64.efi` (or
   `\EFI\BOOT\BOOTAA64.EFI`), and writes the buffer to `\log.txt`:
   * once when the driver is dispatched,
   * every 2 seconds,
   * at `ReadyToBoot`,
   * at `ExitBootServices`.
3. The driver is included from `Include/DXE.inc` and `waffle.dsc`; the
   framebuffer mirror is applied by `../uefi-waffle/patches/uefi-log-buffer.diff` from
   `../uefi-waffle/scripts/build.sh`.

Because `LogToFileDxe` is at the end of the DXE list, the log starts around
BDS.  An assert during early DXE dispatch (before the driver runs) is not
captured; a crash after BDS (e.g. in a bootloader) is.

## Build

```sh
cd ../uefi-waffle
source ../mainline-waffle/scripts/build-env.sh   # puts clang in PATH
./scripts/build.sh .work DEBUG                    # DEBUG for verbose output
# result: .work/uefi/Mu-waffle-0.img
```

`../uefi-waffle/scripts/build.sh` now fails early with a clear message if `clang` is not
in `PATH`.  The DEBUG image rebuilt on 2026-12-12 13:37 contains
`LogToFileDxe` in the compressed FV (`Build/.../FV/Ffs/...LogToFileDxe`):

| file | md5 / sha256 |
| --- | --- |
| `Mu-waffle-0.img` (DEBUG, log enabled) | md5 `ad7771133b6f20ca08db5281208cb29d`, sha256 `e86d1a1f5f10fa832fe5f9e3dbbf36ab4b2b9bd53bfe89ed8cc8c57827889fce` |

RELEASE also works but most `DEBUG()` messages are compiled out; the
assert/exception dump is still captured.

Flash the image to `boot_a` (or `fastboot boot` it for a one-shot test).

## Read the log

With the phone in Linux and the USB NCM link up:

```sh
../uefi-waffle/scripts/read-uefi-log.sh      # -> ../uefi-waffle/uefi-log.txt
```

Manual equivalent:

```sh
P=$(readlink -f /dev/disk/by-partlabel/recovery_a)
dd if=$P of=/tmp/esp.img bs=1M count=100
mount -t vfat -o loop,ro /tmp/esp.img /mnt/esp
cat /mnt/esp/log.txt
umount /mnt/esp
```

`recovery_a` is a raw FAT32 filesystem (100 MiB) written by
`scripts/make-esp.sh`, so mount it via a loop device rather than mounting the
block device directly.

## What the 2026-12-12 crash log showed

The log from the `ArmCpuDxe` hang (after a debugfs `pm8941_sys_off` reset)
contains:

```
[Bds]Booting MsTemp                (x4)
ConvertPages: failed to find range 140000000 - 14000AFFF
Loading driver at 0x000CD83C000 EntryPoint=0x000CD83D000
ConvertPages: failed to find range 1C22E0000 - 1C2310FFF
Loading driver at 0x000CD7E0000 EntryPoint=0x000CD7EBC70
Loading driver at 0x000C6D90000 EntryPoint=0x000C99B828C
SecurityLock::LockType: SOFTWARE_LOCK, ...
Data abort: Translation fault, zeroth level
ESR 0x96000004   FAR 0xDA4B3ADC1D8296C0
ELR 0x00000000CD83F078
ASSERT [ArmCpuDxe] CpuExceptionHandlerLib.c(438)
```

The ELR is in the **fdt-merge bootloader** (`\EFI\BOOT\BOOTAA64.EFI`,
loaded at `0xCD83C000`): `0xCD83F078 - 0xCD83D000 = 0x2078` past its entry,
i.e. `.text` VMA `0x140003078`:

```
140003078: b9400008   ldr w8, [x0]      ; fdt_check_header(), magic read
```

`X0` is the bad pointer `0xDA4B3ADC1D8296C0`, so `fdt_check_header()` was
called with an invalid FDT pointer.

Disassembly of the bootloader shows why: its config-table scan loops over
**every** entry in `SystemTable->ConfigurationTable` and calls
`fdt_check_header(entry->VendorTable)` for each non-NULL `VendorTable`
(`0x140001774..0x14000178c`) without checking the vendor GUID first.  A
config table with an invalid/garbage `VendorTable` pointer therefore
faults.  The four `[Bds]Booting MsTemp` lines show that BDS retried the
boot option four times before the crash, so the crash is a **secondary
failure**: something made the first chain-load return, the bootloader
left a merged-DT config table behind (pointing at a buffer that is no
longer valid), and a later retry dereferenced it.

`ConvertPages: failed to find range` messages indicate the retry path also
hit holes in the UEFI memory map.

## fdt-merge hardening (2026-12-12)

The third-party fdt-merge bootloader source is not public, so the fix is a
binary patch: `../uefi-waffle/tools/patch-fdtmerge.py`.

It uses the unused tail of `.text` (VirtualSize grows from `0x6614` to
`0x6800`) for a 32-byte stub at VMA `0x140007614`:

```
lsr x9, x0, #40        ; reject pointers >= 1 TiB
cbnz x9, bad
cbz x0, bad            ; reject NULL
tst x0, #7             ; reject unaligned
b.ne bad
b 0x140003068          ; original fdt_check_header
bad:
mov w0, #-9
ret
```

Both `fdt_check_header()` calls (`0x14000178c` in the configuration-table
loop, `0x140001a78` for the base DTB) are redirected through the stub.
A garbage `VendorTable` like `0xDA4B3ADC1D8296C0` now returns `-9` instead
of taking a data abort, so Mu no longer asserts.

Build a patched ESP (the kernel Image/DTB come from `esp-waffle/`):

```sh
cp -a esp-waffle /tmp/esp-src-patched
cp patched-BOOTAA64.EFI /tmp/esp-src-patched/EFI/BOOT/BOOTAA64.EFI
SRC_DIR=/tmp/esp-src-patched ./scripts/make-esp.sh \
    /tmp/esp-src-patched/Image /tmp/esp-fdtmerge-patched.img "options ..."
```

The current ESP (2026-12-12) is `artifacts/images/esp-root16g.img`, sha256
`12c62ec59a96fcaef7f92ad7af3cd71265a0ee2bdc7f051c2a697159bcfbb6ab`.
It contains the patched fdt-merge, kernel #17, `root=/dev/sda15`, and an
`arch-old.conf` entry for the old `sde21` root.  It is flashed to
`recovery_a` and a normal boot into the 16 GiB root has been verified.
The old-root image `artifacts/images/esp-fdtmerge-patched.img` (sha256
`7b6ca957…`) is kept for rollback.

Test plan (debugfs-reset repro still deferred):

1. Normal boot is verified (no `ArmCpuDxe` assert on a normal reboot).
2. Reproduce the original failure with
   `echo reset > /sys/kernel/debug/pm8941_sys_off` and check `\log.txt` /
   the screen: the `ArmCpuDxe` assert should be gone.  If the boot still
   fails/retries, the log will show the next failure instead of a crash.
3. Rollback: systemd-boot `arch-old.conf`, or
   `fastboot flash recovery_a artifacts/images/esp-fdtmerge-patched.img`.

Note: this only removes the wild-pointer crash.  The four
`[Bds]Booting MsTemp` retries show that the first chain-load attempt
returned; if that is a separate failure it will still be visible in the
log (but without the Mu assert).

## Still open

* Compare the patched boot with the crash log to see whether the first
  boot attempt now succeeds or which error is next.
* A full fdt-merge replacement (GUID filtering + uninstall its own config
  table) would be cleaner, but needs a loader we build ourselves.
* Use plain `reboot` / `poweroff`; the debugfs reset path is what triggered
  this failure (see `status-2026-12-12-reboot.md`).

## Limitations

* The log buffer is 32 KiB and linear: once full, new output is dropped.
  Increase `Log_Buffer` in `MemoryMapLib.c` and `FrameBufferSerialPortLib`
  together if more is needed.
* `LogToFileDxe` rewrites the file from offset 0 but does not truncate it;
  if a later boot writes less than a previous one, stale bytes remain at
  the end.  `tail`/`grep` still works; truncation can be added with
  `EFI_FILE_PROTOCOL.SetInfo(FileSize)`.
* The driver runs at BDS and later; an assert in early DXE (before BDS) is
  not persisted.
