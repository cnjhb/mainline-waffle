# Reboot/poweroff hang: root cause and fix (2026-12-12, final)

Follow-up to `status-2026-12-11-stability.md`.  The hang first appeared after
the mobile-data (IPA/rmnet) work; it is **not** a modem remoteproc bug.

## Symptom

`reboot` (and `poweroff`) went black and the phone had to be reset by holding
power.  A boot with `modem-start.sh` disabled rebooted normally.

## Root cause (two layers)

### 1. Unbounded GSI transaction wait

During shutdown `ipa_remove()` (the driver's `.shutdown`) tears down the GSI
channels.  `gsi_channel_trans_quiesce()` waited for the last transaction with
an **unbounded** `wait_for_completion()`.  The shutdown path kills `rmtfs`
first; without rmtfs the modem dies, the GSI completion interrupt never
arrives, and `device_shutdown()` blocks forever.  Reproduced with
`modprobe -r ipa` after killing `rmtfs`/`tqftpserv`/`ModemManager`:

```
__gsi_channel_stop
gsi_channel_stop
ipa_endpoint_disable_one
ipa_remove
```

### 2. Full IPA teardown at shutdown is still unsafe

A bounded wait alone is not enough.  With a 200 ms timeout the serial trace
showed:

```
shutdown: 3f40000.ipa
ipa 3f40000.ipa: channel 12 transaction completion timed out
ipa 3f40000.ipa: error -11 attempting to stop endpoint 14
ipa 3f40000.ipa: channel 12 bad state 4 before reset
WARNING: net/core/dev.c:7794 at __netif_napi_del_locked
         gsi_channel_teardown_one -> gsi_teardown -> ipa_remove
ipa 3f40000.ipa: channel 12 bad state 4 before dealloc
```

The channel could not be stopped, so the NAPI/channel state was inconsistent
and the rest of `ipa_remove()` wedged; the 30 s watchdog is what eventually
reset the phone.  Measured from `sync; reboot` to the next kernel start:
**90 s** before the fix.

The correct behaviour is: **do not run the full IPA teardown at shutdown**.
A PMIC cold reset resets the IPA/GSI hardware.

## Fixes

### 1. Bounded GSI wait only for teardown (`gsi.c`)

- `gsi_channel_trans_quiesce(channel, suspend)` uses
  `wait_for_completion_timeout(..., 200 ms)` when `suspend == false`
  (teardown/stop), and keeps the original unbounded wait for the suspend path
  so a runtime suspend cannot leak a transaction/TRE.
- On timeout it logs `channel N transaction completion timed out`, leaks that
  transaction (hardware may still reference it) and lets the caller continue.

This is a module change: `ipa.ko` must be updated together with the Image.

### 2. Minimal IPA shutdown (`ipa_main.c`)

`.shutdown` is no longer `ipa_remove`.  A new `ipa_shutdown()` only calls
`ipa_smp2p_irq_disable_setup()` and returns, leaving the IPA/GSI hardware to
the cold reset.  `.remove` (rmmod) still uses the full `ipa_remove()`.

### 3. Cold reset for reboot/poweroff (`pm8941-pwrkey.c`, `qcom_scm.c`)

The kernel has no EFI runtime services on this device, so `machine_restart()`
falls back to PSCI `SYSTEM_RESET`, a **warm** reset; Mu's `ArmCpuDxe` asserts
after a Linux-initiated warm reset.

- PON Gen3 (`qcom,pmk8350-pwrkey`) uses `PS_HOLD_RST_CTL` = base+`0x52` and
  `CTL2` = base+`0x53` (Gen1/Gen2 keep `0x5a`/`0x5b`, as downstream
  `qpnp-power-on.c` does).
- After writing the reset type, the driver reads it back and only uses the
  PMIC path if the type actually stuck (`ps_hold_configured`).
- High-priority sys-off handlers (`SYS_OFF_MODE_RESTART` and
  `SYS_OFF_MODE_POWER_OFF`) run **after** `device_shutdown()`, so the normal
  shutdown path is still executed; only the final reset source changes.
- `reboot bootloader`/`recovery` (non-empty cmd) and
  `reboot_mode == REBOOT_WARM` stay on the normal PSCI path.
- On failure it falls back to PSCI, so a broken PMIC path cannot turn a
  reboot into a power-off.

`qcom_scm.c` adds the downstream PWR calls:

- `qcom_scm_halt_spmi_pmic_arbiter()` (SVC_PWR 0x01)
- `qcom_scm_deassert_ps_hold()` (SVC_PWR 0x02)

Both return an error instead of being void-only.

### 4. Shutdown watchdog (safety net only)

If some other driver wedges `device_shutdown()`, a 30 s delayed work started
by the reboot notifier halts the SPMI arbiter and deasserts PS_HOLD.  Normal
shutdown never reaches it.

### 5. Debug trigger (`/sys/kernel/debug/pm8941_sys_off`)

Root can write `reset` or `poweroff` to test the PMIC action without going
through `device_shutdown()`.  It is a diagnostic aid, not used by the normal
paths.

**Do not use it for routine reboots (2026-12-12):** one `echo reset` through
this trigger handed Mu a reset it did not survive — the phone stopped at the
`ArmCpuDxe` assert and needed a ~20 s power-button power cycle.  The same
trigger worked on earlier attempts, so the failure is intermittent.  Use the
normal `reboot` / `poweroff` commands; keep the debugfs trigger for
diagnostics only.

The ESP log (`\log.txt`, see `../uefi-waffle/docs/uefi-log.md`) shows that this assert was
a data abort in the third-party fdt-merge bootloader, not in Mu itself: BDS
retried the boot option four times, and the bootloader's config-table scan
called `fdt_check_header()` on a stale/garbage `VendorTable` pointer.

### 6. Mobile data: persistent `WWAN disabled` (separate bug)

`nmcli radio wwan off` (from the earlier modem-isolation test) is persisted by
NetworkManager.  Every boot then had `WWAN disabled` and no data even though
ModemManager showed a registered modem.  `modem-start.sh` now forces
`nmcli radio wwan on` and `mmcli -m 0 --enable` in its retry loop.

### 7. `reboot-fastboot.sh` does not enter fastboot (2026-12-12)

The helper writes the `bootonce-bootloader` command into the misc
`bootloader_message`, but the current ABL → `boot_a` (Mu) path ignores it:
the phone just performs a normal reboot into Linux.  Do not rely on it for
fastboot.  Use the hardware key combo (Volume Down + Power), or
`adb reboot bootloader` from Android.  From Linux, partitions can be
written directly with `dd` and a normal `reboot` (this is how
`recovery_a` was updated without fastboot).

### 8. Root filesystem moved to the 16 GiB partition (2026-12-12)

The 535 MiB `/dev/sde21` root was 100 % full.  The root filesystem
(except `/usr`, which already lived there) was copied into the 16 GiB f2fs
`/dev/sda15`; the ESP `arch.conf` now uses `root=/dev/sda15` and the old
root is available as `arch-old.conf` (`root=/dev/sde21`) from the
systemd-boot menu.  `waffle.start` no longer mounts/binds sda15 over
`/usr`; the old root's copy still does.  Root is now 16 GiB with ~14 GiB
free; the first boot took ~2–3 minutes (USB enumerated at ~186 s).

## Validation (2026-12-12)

- **Reboot** with modem + mobile data active: `sync; reboot` → next kernel
  start = **59 s** (was 90 s).  The ~31 s IPA teardown hang is gone; the
  remaining time is the PMIC cold reset + Mu/ABL/UEFI boot.  The phone returns
  to Linux by itself, no `ArmCpuDxe` assert.
- **Poweroff** with the USB cable unplugged: the phone stays off; short press
  powers on.  With USB connected it immediately auto-boots because VBUS is
  present (hardware behaviour, not a kernel reset).
- PON register after reboot: `0x1352 = 0x07` (HARD_RESET); after poweroff:
  `0x1352 = 0x04` (SHUTDOWN).
- **Mobile data** after reboot: `qmapmux0.0` gets IPv4+IPv6 automatically
  (`nmcli` active `cbnet`, `mmcli state: connected`).
- **Do not test with `echo b > /proc/sysrq-trigger`**: emergency restart
  bypasses the sys-off handlers and still hits the Mu `ArmCpuDxe` assert.
  The `pm8941_sys_off` debugfs `reset` trigger has the same intermittent
  risk — use plain `reboot` / `poweroff`.

## Artifacts (final)

| file | md5 / sha256 |
| --- | --- |
| `kernel-rc7/out/arch/arm64/boot/Image` | md5 `33cd69fdd680f9d2704dcb5d5b7e07f3` |
| `kernel-rc7/out/drivers/net/ipa/ipa.ko` | md5 `b27ee7c009ac54ad094680aa8431b0e7` |
| `ipa.ko.zst` (installed form) | md5 `262d48766c07c47032cd419f483197df` |
| `kernel-rc7/out/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle.dtb` | md5 `358af0792df7f32313689898dc5b6588` |
| `esp-recovery48.img` | sha256 `5de48aedab8a2dd62c93cda2f93a71b395f4fc0d51049387505de1fcb0d1a9f7`, md5 `2e61bbe04b0dd52f8a78097a6bf04cc3` |

The ESP image is exactly 100 MiB and carries the same DTB as ESP42
(`/waffle.dtb`).  `esp-recovery48.img` and `ipa.ko.zst` are in
`/tmp/opencode/http/` for transfer over the USB NCM link.

Patches (regenerated after this change):

- `patches/waffle-kernel-2026-12-12.patch` — full delta from `d36ee4af9ad9`
  (includes the untracked `tfa9874.c`, `lyt808.c`, `waffle_defconfig`)
- `patches/waffle-kernel-2026-12-12-gsi-pmic.patch` — delta on top of tag
  `waffle-2026-12-11` (`7f1e4b9a`)
- `patches/waffle-kernel-2026-12-12.mbox` — one-commit mbox, applies with
  `git am`

The tree is deliberately **not committed**, so `uname -r` stays
`7.3.0-rc7-00004-gd36ee4af9ad9-dirty` and the installed module path remains
valid.

## Install (Linux already booted)

```sh
# 1. update the IPA module (zstd-compressed on this rootfs)
wget -O /tmp/ipa.ko.zst http://10.0.0.1:8000/ipa.ko.zst
cp /tmp/ipa.ko.zst \
   /usr/lib/modules/$(uname -r)/kernel/drivers/net/ipa/ipa.ko.zst

# 2. write the new ESP to recovery_a (100 MiB, same as the partition)
wget -O /tmp/esp48.img http://10.0.0.1:8000/esp-recovery48.img
dd if=/tmp/esp48.img of=/dev/disk/by-partlabel/recovery_a bs=1M
sync
md5sum /dev/disk/by-partlabel/recovery_a      # 2e61bbe04b0dd52f8a78097a6bf04cc3

# 3. boot the new kernel.  If the running kernel is an old one, power off
#    and power on (do NOT use SysRq b: it bypasses the PMIC handlers and
#    trips the Mu ArmCpuDxe assert).
```

From Android back to Linux:

```sh
adb root
adb push uefi-waffle/.work/uefi/Mu-waffle-0.img /data/local/tmp/mu.img
adb shell 'dd if=/data/local/tmp/mu.img of=/dev/block/by-name/boot_a bs=1M; sync'
adb shell 'sync; reboot -p'      # power off, then press power
```

## Debug images (not for production)

`esp-recovery44-debug.img`, `esp-recovery46-debug.img` and
`esp-recovery47-debug.img` were used to trace the shutdown.  They use
`console=ttyGS0,115200`; 44 also used `initcall_debug` (floods the console and
must be used with audio disabled).  ESP47 additionally skips
`a600000.usb` shutdown so the console survives to IPA.  Do not flash these as
the daily driver; ESP48 is the production image.

## Remaining work

- Earpiece is working (top TFA9874 `0x34`); see
  `status-2026-12-12-earpiece.md`.  In-call (modem voice) audio is still
  untested/missing.
- Audio speaker requires `audio-start.sh` (currently restored).
