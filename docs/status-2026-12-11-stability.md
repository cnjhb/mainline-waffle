# Stability / boot-time notes (2026-12-11)

This is the follow-up to the WiFi+modem work.  Three things were addressed:
boot latency, the warm-reboot UEFI assert, and the remaining diagnostics
(udevd, IMEI, QRTR tracing).

## Boot latency

Measured with the old `waffle.start` (kernel start = t=0):

```
2.14  w-mounts
2.85  w-udev
3.89  w-adsp
6.07  w-gadget          (telnet reachable)
7.63  w-display
15.46 w-modem           <- 7.8 s gap for Bluetooth + audio
17.49 w-phosh
17.49 w-end
```

Two causes:

1. **Bluetooth/audio blocked Phosh by ~8 s.**  `waffle.start` waited for
   `hci0` (up to 20 s), slept 2 s, retried `bluetoothd` up to 4 times, then
   started PipeWire with another `sleep 2`.  All of that now lives in
   `/usr/local/sbin/bt-audio-start.sh` and runs in the background
   (`w-btaudio`).  Phosh no longer waits for Bluetooth.
2. **ModemManager started 60 s late.**  `modem-start.sh` waited for a
   remoteproc named `mpss`, but on this kernel the modem remoteproc is named
   **`modem`**.  The loop therefore always timed out after 60 s before doing
   the SIM/primary-GW setup and starting MM.  The check now accepts
   `modem|mpss`.

Expected on the next cold boot: `w-btaudio`/`w-modem` around 8-9 s and
`w-phosh` around 10 s; `mpss state: running (waited 0s)` and MM up ~60 s
earlier than before.

### Verified on a cold boot (2026-12-11)

```
2.22  w-mounts
2.98  w-udev
4.01  w-adsp
6.11  w-gadget          (telnet reachable)
7.30  w-btaudio
7.30  w-modem
7.64  w-display
9.33  w-phosh           <- was 17.49 s
9.34  w-end

modem.log:
  === modem-start at 7.30 ===
  mpss state: running (waited 2s)      <- was a 60 s timeout
  uim aid: A0:00:... (waited 0s)
```

`wlan0` connected and mobile data had IPv4+IPv6 by ~20-25 s uptime
(`10.4.142.195/29`), `ping -I qmapmux0.0 223.5.5.5` 0% loss.  Bluetooth was
ready at 12.5 s and PipeWire at 15.5 s, both after Phosh, in the background;
udevd did not restart (`/var/log/udev-restarts` empty).

## Warm reboot asserts in Mu UEFI (important)

After a few `reboot -f` cycles, the phone sometimes came up to a Mu UEFI
assert:

```
ArmCpuDxe
CpuExceptionHandlerLib.c
```

This is before any Linux code runs.  A true power-off (`poweroff`, or holding
power until the PMIC drops) followed by a power-on always recovered it.  The
shutdown console (`console=ttyGS0,115200`, added on ESP39) showed the kernel
shutting down normally up to `sd 0:0:0:4: [sde] Synchronizing SCSI cache`;
the assert happens when UEFI starts on the warm reset, not in the kernel
shutdown path.

**Rule: do not warm-reboot into UEFI.**

```sh
sync
poweroff          # then press power to boot
```

This applies when `boot_a` contains Mu UEFI (i.e. when booting Linux).  It
does *not* affect switching to Android: Linux -> Android writes the Android
boot image and can use a normal reboot, because UEFI is not involved.

The `ArmCpuDxe` assert is a Mu/hardware warm-reset issue; the only reliable
workaround found so far is the cold power cycle.

## udevd

On several earlier boots udevd died shortly after start-up; a watchdog in
`waffle.start` respawns it and re-emits net events.  On the recent boots it
stayed alive (PID 291/292 from ~3.8 s, no segfault in dmesg), and the
watchdog has not fired.  Restarts are now logged:

```
/var/log/udev-restarts      # "<uptime> restart" per respawn
```

If it starts firing again, run `udevd --debug` manually (kill the daemon
first; the watchdog will not interfere while the debug instance is alive) and
inspect `/var/log/udevd-debug.log`.

## IMEI

`qmicli -d qrtr://0 --dms-get-ids` reports:

```
ESN:  80A3A8FC
IMEI: unknown
MEID: A0000118E0815F
```

ModemManager shows the same (`equipment id: 80A3A8FC`).  The IMEI lives in the
static NV (`oem_stanvbk`), which we deliberately do not serve: with it the
modem asks for a non-existent `rf_static_505_00_00.mbn` and asserts in
`rf_nr5g_instance.c`.  ESN/MEID are present and data works; the IMEI is a
known limitation until a sanitised NV (RF card removed) can be served.

## QRTR tracing is now opt-in

The automatic `trace_pipe` capture was removed from `waffle.start`.  Use:

```sh
qrtr-trace.sh on  [/var/log/qrtr.trace]
qrtr-trace.sh off
```

The raw trace dumps from the WiFi debugging were removed from git during
the 2026-12-15 docs cleanup (kept locally under `artifacts/logs/legacy-docs/`).

## Known transient

On one boot the first data bearer came up **IPv6-only** (no IPv4 on
`qmapmux0.0`); `nmcli con down cbnet && nmcli con up cbnet` brought up
`10.51.9.72/28` and IPv4 worked.  Watch whether this recurs after the
`mpss`-name fix; if it does, add an IPv4-presence check/retry to the
`modem-start.sh` retry loop.
