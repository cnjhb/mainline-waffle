# Waffle (OnePlus 12) — how to reproduce this tree

This is the index of everything that makes the current working Linux system.
The device-specific narrative lives in the other `docs/status-*.md` files;
this file is the "what to copy / build / flash" checklist.

## What is in the repo

| Path | Purpose |
|---|---|
| `../waffle-kernel/patches/waffle-kernel-2026-12-11.patch` | full kernel delta over the 7.3-rc7 base (`git apply`) |
| `../waffle-kernel/patches/waffle-kernel-2026-12-11.mbox` | same delta as a git patch (`git am`) |
| `../waffle-kernel/configs/kernel-config-2026-12-11` | the exact `out/.config` used for the working Image |
| `../waffle-kernel/arch/arm64/configs/waffle_defconfig` | defconfig variant (committed) |
| `rootfs-overlay/etc/init.d/waffle-*` | OpenRC services (early hw, panel, USB gadget, udev watchdog, Bluetooth/audio, modem, Phosh) |
| `rootfs-overlay/etc/init.d/upowerd` | OpenRC service for UPower |
| `rootfs-overlay/etc/NetworkManager/system-connections/cbnet.nmconnection` | mobile-data APN profile |
| `esp-waffle/` | systemd-boot tree (EFI + loader entry; generated Image/DTB/initramfs are local-only) |
| `artifacts/images/esp-root16g.img` | current ESP image (local artifact): kernel #17 + patched fdt-merge, `root=/dev/sda15`; flashed to `recovery_a` |
| `artifacts/images/esp-fdtmerge-patched.img` | previous ESP with `root=/dev/sde21` (old root); keep for rollback |
| `artifacts/images/esp-recovery*.img` | earlier ESP images (local artifacts, old root) |
| `../uefi-waffle/.work/uefi/Mu-waffle-0.img` | Mu UEFI, flashed to `boot_a` for Linux |
| `../uefi-waffle/Platforms/OnePlus/wafflePkg/Drivers/LogToFileDxe/` | Mu debug log to `\log.txt` on the ESP |
| `../uefi-waffle/scripts/read-uefi-log.sh` | fetch `\log.txt` from the phone's ESP |
| `../uefi-waffle/tools/patch-fdtmerge.py` | harden the fdt-merge bootloader against bad config-table pointers |
| `../uefi-waffle/patches/uefi-basecore.diff` | Mu_Basecore local fixes needed for a clean Mu build |
| `../uefi-waffle/patches/uefi-log-buffer.diff` | mirror framebuffer debug output into the `\log.txt` buffer |
| `../uefi-waffle/docs/uefi-log.md` | UEFI log setup and crash analysis (in UEFI repo) |
| `artifacts/dl/out/boot.img` | stock Android boot (local artifact), flashed to `boot_a` for Android |
| `scripts/make-esp.sh` | rebuild the ESP image |
| `scripts/build-env.sh` | clang/ccache environment |
| `scripts/` | build scripts and host helpers (`tn2.py` telnet, serial helpers, modem/EFS firmware, Android switch) |
| `initramfs/` | custom initramfs init script + build notes |
| `../waffle-kernel/` | kernel source branch `waffle`, configs, patches, build output |
| `../uefi-waffle/` | Mu UEFI platform/resources/patches/scripts (separate repo) |
| `artifacts/` | local build outputs/images/downloads (git-ignored) |
| `firmware/ath12k/WCN7850/hw2.0/` | working WCN7850 firmware and patched `board-2.bin` |
| `firmware/qcom/sm8650/SM8650-MTP-tplg.bin` | AudioReach topology with SECONDARY_MI2S on SD1 |
| `topology/SM8650-WAFFLE-SD1.m4`, `topology/README.md` | topology source and build instructions |
| `rootfs-overlay/etc/pipewire/pipewire.conf.d/50-alsa-speaker.conf` | direct PipeWire sink for `hw:0,1` |
| `rootfs-overlay/etc/init.d/waffle-audio` | delayed audio card load + speaker route |
| `rootfs-overlay/usr/local/sbin/audio-route.sh` | `earpiece` / `speaker` / `toggle` output routing |
| `rootfs-overlay/usr/share/applications/audio-route-toggle.desktop` | Phosh launcher for the earpiece/speaker toggle |
| `docs/status-2026-12-12-earpiece.md` | earpiece root cause (top TFA9874 0x34, not WCD EAR) |
| `docs/status-2026-12-11-audio.md` | speaker bring-up notes and known issues |
| `docs/packages-2026-12-11.txt` | full installed package list with versions |
| `docs/apk-world-2026-12-11.txt` | explicit (top-level) package list |
| `docs/status-2026-12-11-modem-data.md` | mobile-data configuration and gotchas |
| `docs/status-2026-12-11-wifi.md` | WiFi root causes, fixes and verification |

## Kernel

Base: Linux **7.3-rc7**, commit `d36ee4af9ad9`.  The bring-up (DTS, IPA
endpoints, QRTR fix, pwrseq reset, ...) plus the 2026-12-12 reboot fix (GSI
quiesce timeout, PON Gen3 cold reset) is exported as
`../waffle-kernel/patches/waffle-kernel-2026-12-12.patch` (plain diff) and
`../waffle-kernel/patches/waffle-kernel-2026-12-12.mbox` (`git am`).  The delta on top of tag
`waffle-2026-12-11` (`7f1e4b9a`) is also available as
`../waffle-kernel/patches/waffle-kernel-2026-12-12-gsi-pmic.patch`.

After the 2026-12-15 split, the kernel is its own repository at
`../waffle-kernel` (branch `waffle`, currently `f7a2667f0a2b` on top of
`d36ee4af9ad9`); `configs/` and `patches/` live there.

The kernel delta is now committed in the standalone `../waffle-kernel` repo
(branch `waffle`).  Note that committing changes `git describe` and therefore
`uname -r`: the prebuilt modules on the phone were installed under
`/usr/lib/modules/7.3.0-rc7-00004-gd36ee4af9ad9-dirty/`, which came from the
old dirty tree at `d36ee4af9ad9`.  After rebuilding, either reinstall the new
modules or pin the localversion if the old module path must match.

Rebuild from the kernel repo (inside `../waffle-kernel/`; branch `waffle`
already has the delta committed):

```sh
cp configs/kernel-config-2026-12-11 out/.config
source ../mainline-waffle/scripts/build-env.sh   # optional: clang 22 + ccache
make O=out ARCH=arm64 LLVM=1 -j$(nproc) \
     Image modules qcom/sm8650-oneplus-waffle.dtb
```

`patches/` in the kernel repo keeps exported snapshots of the delta for
rebasing onto a clean Linux tree.

`scripts/build-env.sh` prepends `toolchain/ccache/bin` (`clang`/`clang++` symlinks to
`ccache`) and leaves `CC` unset, so `LLVM=1` still records `clang`.  Do **not**
export `CC="ccache clang"`: that changes the recorded command line and forces
a full rebuild.  The cache (`~/.cache/ccache`, 20G) only speeds up full
rebuilds after it has been warmed by one complete build with the same
compiler/config/flags.

To force a full rebuild, use `make O=out ARCH=arm64 LLVM=1 clean` and then
build normally.  Do **not** use `make -B`: it tries to remake `.config`,
whose Makefile rule is a hard error when the file already exists.

Expected outputs (2026-12-12 final build):

```
Image  55183872 bytes  md5 33cd69fdd680f9d2704dcb5d5b7e07f3
dtb    sm8650-oneplus-waffle.dtb  md5 358af0792df7f32313689898dc5b6588
ipa.ko drivers/net/ipa/ipa.ko    md5 b27ee7c009ac54ad094680aa8431b0e7
ipa.ko.zst (installed form)      md5 262d48766c07c47032cd419f483197df
```

Install modules to the Linux partition (mounted as `/usr` on the phone) and
copy the Image/DTB into the ESP, or rebuild the ESP:

```sh
cp ../waffle-kernel/out/arch/arm64/boot/Image            esp-waffle/Image
cp ../waffle-kernel/out/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle.dtb \
                                                   esp-waffle/waffle.dtb
./scripts/make-esp.sh ../waffle-kernel/out/arch/arm64/boot/Image \
    artifacts/images/esp-root16g.img
```

The ESP loader entry boots:

```
options earlycon=efifb console=tty0 root=/dev/sda15 rootfstype=f2fs \
        rootwait rw init=/sbin/init ignore_loglevel loglevel=8 panic=0
```

`/dev/sda15` is the 16 GiB f2fs root.  The ESP also carries
`loader/entries/arch-old.conf`, which boots the old 535 MiB root
(`root=/dev/sde21`) and is reachable from the 3 s systemd-boot menu; the
current image is `artifacts/images/esp-root16g.img` (sha256
`12c62ec59a96fcaef7f92ad7af3cd71265a0ee2bdc7f051c2a697159bcfbb6ab`).

## Firmware

Firmware lives on the 16 GiB f2fs root (`/dev/sda15`) under
`/usr/lib/firmware/qcom/sm8650/`.  It is copied from the phone's own
firmware partitions; nothing is downloaded:

- `scripts/modem-fw.sh` copies from `modem_a` (`/dev/sde6`, vfat):
  `modem.mdt` + `modem.b*`, `modem_dtb.mdt` + `modem_dtb.b*`,
  `ipa_fws.mdt` + `ipa_fws.b*`, `adsp.mdt` + `adsp.b*` + `adsp_dtb.*`,
  `cdsp.mdt` + `cdsp.b*` + `cdsp_dtb.*`, `modem_pr/`, `modem_oem/`,
  `modemr.jsn`.

The modem firmware is loaded by `qcom_q6v5_pas` (MPSS).  **Do not** serve
the `oplusstanvbk` OEM NV: with it the modem requests
`rf_static_505_00_00.mbn` and asserts (`rf_nr5g_instance.c:549`).  rmtfs
uses `-r -P`, so only the real EFS partitions (`modemst1/2`, `fsg`, `fsc`)
are exposed, read-only.

### WiFi firmware (WCN7850 / ath12k)

Copied from the repo, not from a partition:

```sh
mkdir -p /usr/lib/firmware/ath12k/WCN7850/hw2.0
cp firmware/ath12k/WCN7850/hw2.0/{amss.bin,m3.bin,board-2.bin} \
   /usr/lib/firmware/ath12k/WCN7850/hw2.0/
```

| file | md5 | source |
|---|---|---|
| `amss.bin` | `ee2f1a64994b2de02b2bc3c4a712b778` | linux-firmware main (WLAN.HMT.1.1.c7-00108) |
| `m3.bin` | `88c1590d7203e901b3a1206ef738a604` | linux-firmware main |
| `board-2.bin` | `61b65e28274e57f45e4530568dea7a76` | linux-firmware main, patched |

`board-2.bin` is patched so its OnePlus 12 entry matches the PCI subsystem
ID the phone actually reports (`17cb:1107` instead of the OEM `3378`):

```sh
scripts/patch-ath12k-board.py board-2.bin.orig board-2.bin
```

Details and why each of the three failures had to be fixed are in
`docs/status-2026-12-11-wifi.md`.

### Speaker topology (AudioReach)

The speaker backend needs the SECONDARY_MI2S interface on **SD1**:

```sh
cp firmware/qcom/sm8650/SM8650-MTP-tplg.bin \
   /usr/lib/firmware/qcom/sm8650/SM8650-MTP-tplg.bin
```

It is generated from `topology/SM8650-WAFFLE-SD1.m4`; see
`topology/README.md` for the m4/alsatplg commands and md5s.

## Root filesystem

Alpine (v3.25, USTC mirror) on the 16 GiB f2fs **`/dev/sda15`** (label
`linuxroot`), mounted as `/` with 14+ GiB free.  `/usr` is a normal directory
on that filesystem (it used to be a separate bind mount from `sda15`).
`/lib/modules` is a symlink to `/usr/lib/modules/<uname -r>`.

The old 535 MiB root (`/dev/sde21`, label `waffleroot`) is kept intact as a
fallback; its own `/etc/waffle.start` still mounts `sda15` at `/mnt/lx` and
binds `/mnt/lx/usr` over `/usr`.  The new root uses **OpenRC** and has no
`/etc/waffle.start`.

Install the explicit package set from `docs/apk-world-2026-12-11.txt`
(the full versioned list is in `docs/packages-2026-12-11.txt`), then copy
the overlay over `/`:

```sh
cp -a rootfs-overlay/. /
chmod 600 /etc/NetworkManager/system-connections/cbnet.nmconnection
```

The overlay includes `/etc/inittab` with the standard Alpine OpenRC
runlevel lines and `ttyGS0::respawn:/bin/sh -i`, plus the runlevel symlinks
for both the base OpenRC services and the Waffle-specific services:

- `sysinit`: `devfs`, `dmesg`, `fsck`, `hwdrivers`, `modules`, `procfs`,
  `root`, `sysctl`, `sysfs`, `udev`, `udev-trigger`, `udev-settle`
- `boot`: `bootmisc`, `hostname`, `hwclock`, `localmount`, `loopback`,
  `mtab`, `seedrng`, `swap`, `udev-postmount`, `waffle-bootctl`,
  `waffle-early`, `waffle-panel`, `waffle-usb`, `waffle-udev-watchdog`
- `default`: `dbus`, `polkit`, `upowerd`, `wpa_supplicant`,
  `networkmanager`, `tqftpserv`, `rmtfs`, `seatd`, `waffle-bt`,
  `waffle-audio`, `waffle-modem`, `waffle-phosh`

Service responsibilities:

1. `waffle-bootctl` (boot): runs `qbootctl -m` after udev-settle (with
   fallback links for `/dev/disk/by-partlabel/boot_a` and `boot_b`) and logs
   to `/var/log/qbootctl.log`.  No slot is hardcoded: qbootctl uses the
   current slot from `androidboot.slot_suffix` if present, otherwise the
   active slot from the Qualcomm GPT attributes.  This marks the current
   slot successful so ABL does not exhaust its 7 retries and fall back to
   Android.
2. `waffle-early` (boot): fixes the dbus setuid launch helper, starts the
   ADSP remoteproc (looked up by `name == adsp`), disables PCIe ASPM,
   loads `pci-pwrctrl-pwrseq`/`ipa`/`rmnet`, and cleans stale `/run` state.
3. `udev` + `udev-trigger` + `udev-settle` (sysinit): standard eudev
   services.  `waffle-udev-watchdog` restarts udevd if it dies and
   re-emits net events (`udevadm trigger --subsystem-match=net`).
4. `waffle-panel` (boot): waits for `fb0`, does the blank/unblank cycle and
   sets backlight to ~60 % (2000).
5. `waffle-usb` (boot): configfs ACM + NCM gadget, `usb0` 10.0.0.2/24 with
   default route metric 1000, telnetd on :23; NetworkManager leaves `usb0`
   unmanaged (`99-usb0-unmanaged.conf`).
6. `dbus`, `polkit`, `upowerd`, `wpa_supplicant` (`-u`, D-Bus mode),
   `networkmanager`: standard OpenRC services.
7. `tqftpserv`, `rmtfs` (read-only EFS, starts MPSS), then `waffle-modem`:
   waits for the modem remoteproc (`name` is **`modem`** on this kernel;
   `mpss` is also accepted), does **sim-primary** (slot 1 USIM AID, power
   off other slots, activate `primary-gw-provisioning`) before starting
   the standard `modemmanager` service with `rc-service modemmanager start`,
   then retries `nmcli con up cbnet` until NM reports it active.
8. `seatd`, then `waffle-phosh`: sets `/dev/shm`, DRM/input permissions,
   creates `/run/user/1000`, starts `dbus`/`seatd` and `phosh-session` as
   `user`.
9. `waffle-bt`: loads `qcom_geni_serial`/`hci_uart`, waits for `hci0`,
   sets the stable public BD address with `btmgmt public-addr`, starts
   `bluetoothd` (retrying/restarting if the mgmt registration raced), then
   starts the user PipeWire/WirePlumber/pipewire-pulse session via
   `/usr/local/bin/start-audio.sh`.
10. `waffle-audio`: polls `/sys/kernel/debug/q6apm_spf_ready`, loads the
   audio machine/codec modules including `snd-soc-tfa9874`, enables the
   speaker route, restarts PipeWire once the ALSA card exists, and sets the
   `alsa_speaker` volume to 60 %.

`user` (uid 1000) must exist and be in groups `video,input,audio,render,seat`;
the seatd service uses its default `-g seat`.

## Boot chain and switching

- `boot_a` holds `Mu-waffle-0.img` (Mu UEFI, 2.1 MB).  The image is built
  DEBUG with `LogToFileDxe`: the UEFI debug output is persisted to
  `\log.txt` on the ESP.  Fetch it with
  `../uefi-waffle/scripts/read-uefi-log.sh` and see `../uefi-waffle/docs/uefi-log.md`.
- UEFI boots the ESP (`recovery_a`, FAT32) via systemd-boot; the ESP carries
  `Image` + `waffle.dtb` and the loader entry above.
- The ESP is flashed to `recovery_a` if it is ever lost:
  `fastboot flash recovery_a artifacts/images/esp-root16g.img` (or `dd` it; the FAT uses
  512-byte logical sectors, so Linux on the phone cannot mount it because the
  eMMC reports 4096-byte sectors — edit/rebuild it on the host instead).

Current slot (2026-12-12): the phone is back on **slot `a`** (Linux):
`boot_a` = Mu UEFI (DEBUG + `LogToFileDxe`), `recovery_a` =
`artifacts/images/esp-root16g.img` (`root=/dev/sda15`), and the 16 GiB f2fs root holds
Alpine/Phosh.  Android remains on slot `b` (`fastboot --set-active=b`).

Switch to Android without fastboot (works from Linux or Android root):

```sh
# Linux -> Android (UEFI is not involved; a warm reboot is fine)
dd if=artifacts/dl/out/boot.img of=/dev/disk/by-partlabel/boot_a bs=1M
reboot
# Android -> Linux: write Mu UEFI, then POWER OFF (do not warm-reboot into
# UEFI: a warm reset can assert in Mu's ArmCpuDxe/CpuExceptionHandlerLib)
adb push ../uefi-waffle/.work/uefi/Mu-waffle-0.img /data/local/tmp/mu.img
adb shell 'dd if=/data/local/tmp/mu.img of=/dev/block/by-name/boot_a bs=1M; sync'
adb shell 'sync; reboot -p'      # power off, then press power
```

(`scripts/to-android-dd.sh` automates the first one.)

Entering fastboot: use Android `adb reboot bootloader` or, from power off,
hold **Volume Down + Power**.  **Do not use `reboot-fastboot.sh` from Linux:**
OPPO's ABL ignores the misc `bootonce-bootloader` command on this device, so it
does not enter fastboot.

## Verification

- `rc-status` shows all `sysinit`, `boot` and `default` services started;
  `/var/log/waffle-usb.log`, `/var/log/waffle-panel.log`,
  `/var/log/bt-audio.log`, `/var/log/audio.log` and `/var/log/modem.log`
  show the bring-up steps.
- `remoteproc*:name == modem` (or `mpss`) is `running`; no `rf_nr5g` assert
  in dmesg.
- `mmcli -L` shows `Modem/0`; `nmcli device` shows `qrtr0 gsm connected`.
- `ip -4 addr show qmapmux0.0` has an address, the default route is
  `default via <gw> dev qmapmux0.0 metric 700`.
- `ping -c3 223.5.5.5` and an HTTP fetch work without touching usb0.
- `nmcli device` shows `wlan0 wifi connected`; `ping` through `wlan0` works.
- Epiphany is installed (`org.gnome.Epiphany.desktop`) for a UI test.
- After ~20 s uptime, `/proc/asound/cards` shows `SM8650-MTP`;
  `wpctl status` (as user 1000) shows the `TFA9874 Speaker` sink; playing
  with `speaker-test -D pulse -c2 -t sine -l1` is audible.
- `/var/log/udev-restarts` stays empty (the watchdog only writes there when
  udevd actually dies).

## Known issues

- udevd dies on its own (eudev 3.2.15 on kernel 7.3); the watchdog masks it.
  Without it, MM never sees the rmnet mux link and disables the modem.
- IMEI reports `unknown` (the per-device static NV is not served); data still
  works on the tested APN.
- Dual-SIM: `waffle-modem` powers off the non-primary slot because MM
  re-creates the modem when two cards are powered.  Dual-SIM is not fixed.
- Calls/SMS not tested; camera/sensors/suspend still open.
- Speaker audio is ready at ~22 s: `waffle-audio` polls
  `/sys/kernel/debug/q6apm_spf_ready` and loads the card once at readiness
  (the q6apm's own 5 s wait is not enough, and an early machine-driver probe
  poisons its state).  See `docs/status-2026-12-11-audio.md`.
- The top speaker was confirmed; `0x34` is channel 0/LEFT (top/earpiece)
  and `0x35` is channel 1/RIGHT (bottom).  Only `tfa_left` is in the DAI
  link; `audio-route.sh earpiece` powers the bottom amp down for the
  earpiece route (see `docs/status-2026-12-12-earpiece.md`).
- The WCD9395 is the USB-C headset/microphone codec.  It is **not** wired
  to the earpiece; the earpiece is the top TFA9874.
- PipeWire uses the direct `hw:0,1` sink; the ACP/UCM profile currently
  stays `off` (see the audio doc).
- **Do not warm-reboot into Mu UEFI.**  `reboot`/`reboot -f` can make Mu
  assert in `ArmCpuDxe`/`CpuExceptionHandlerLib.c`.  Use `sync; poweroff`
  and press power.  See `docs/status-2026-12-11-stability.md`.
- `wlan0` depends on the patched `board-2.bin`; a pristine upstream file will
  make ath12k fail with "failed to fetch board data" (see
  `docs/status-2026-12-11-wifi.md`).
