# Waffle (OnePlus 12) — mobile data working (2026-12-11)

## Result

Cold boot → mobile data is up automatically via NetworkManager:

```
qrtr0  gsm  connected  cbnet
qmapmux0.0  inet 10.x.x.x/30 + IPv6
default via <gw> dev qmapmux0.0 proto static metric 700
ping 223.5.5.5: 0% loss
wget http://mirrors.ustc.edu.cn/alpine/: rc=0
```

Carrier: China Broadnet (MCC 460 / MNC 15), APN `cbnet`, IPV4V6.

## What had to be done

### 1. Firmware / EFS

- Firmware copied from `modem_a` (`/dev/sde6`, vfat) into
  `/usr/lib/firmware/qcom/sm8650/`:
  `modem.mdt` + `modem.b*`, `modem_dtb.mdt` + `modem_dtb.b*`,
  `ipa_fws.mdt` + `ipa_fws.b*`, `modem_pr/`, `modem_oem/`, `modemr.jsn`.
- **Do not use NV dumps / the OEM NV.** `rmtfs -r -P -s` serves the real
  EFS partitions read-only (`modemst1/2`, `fsg`, `fsc`). Nothing is ever
  written to the IMEI/calibration partitions.
- Using OnePlus' `oplusstanvbk` (static NV) makes the modem request
  `rf_static_505_00_00.mbn` and crash in `rf_nr5g_instance.c:549`; that
  file does not exist in the device's or the OTA's modem partition. So
  the static NV must stay unserved (`rmtfs -P` does not know it).

### 2. Kernel (already in our tree)

- SM8650 IPA endpoint data (consumer endpoints 17/22/24, qmap flags) —
  this is what makes **downlink** work. Without it, the bearer connects
  but no downlink packets arrive (advokat11's port has this symptom).
- `net/qrtr/af_qrtr.c` + `ns.c`: resend the **endpoint-level** HELLO
  (`qrtr_resend_hello()`) when an endpoint's initial HELLO never made it out,
  called from `ctrl_cmd_hello()`.  This lets the modem announce its services
  without the NS-level HELLO that broke the WCN7850 (see
  `docs/status-2026-12-11-wifi.md`).

### 3. Userspace

`/usr/local/sbin/modem-start.sh`:

1. `modprobe ipa` + `modprobe rmnet`
2. `tqftpserv &`
3. `rmtfs -r -P -s &` (read-only real EFS, starts MPSS; log in
   `/var/log/rmtfs.log`)
4. wait for the modem remoteproc (`name` is `modem` on this kernel;
   `mpss` is accepted too) state `running`
5. **sim-primary**: wait for the UIM service, read the USIM AID from
   physical slot 1, power off the other slot(s), and activate the
   `primary-gw-provisioning` session with that AID (deactivate old
   sessions first). This must run **before ModemManager**.
6. start `ModemManager`
7. retry loop: wait for `mmcli -L` to show a modem, then
   `nmcli con up cbnet` until NM reports it active.

The NM connection is persistent:

```
nmcli con add type gsm ifname qrtr0 con-name cbnet apn cbnet
```

### 4. Boot gotchas (the important ones)

- **udevd dies after start-up.** If it is dead when MM creates
  `qmapmux0.0` (rmnet mux link over `rmnet_ipa0`), MM never sees the
  netdev and times out with
  `Timed out waiting for link port 'net/qmapmux0.0'`, then disables the
  modem. `waffle.start` now runs a udevd watchdog that restarts it and
  re-emits net events (`udevadm trigger --subsystem-match=net`).
- The modem boots in `shutting-down` mode; ModemManager brings it online
  during init. Starting MM before the QMI/UIM services are ready can make
  the first attempt fail; the retry loop covers this.
- **`nmcli radio wwan off` persists across reboots.** NetworkManager stores
  the WWAN radio state, so the earlier modem-isolation test left every
  subsequent boot with `WWAN disabled` and no data, even though
  ModemManager reported a registered modem (`state: registered`,
  `packet service state: attached`) and the SIM was fine.  The
  `modem-start.sh` retry loop now forces `nmcli radio wwan on` and runs
  `mmcli -m 0 --enable` before activating `cbnet`.
- The USB (NCM) debug link default route must not win over mobile data:
  `ip route add default via 10.0.0.1 metric 1000` (mobile data is
  metric 700).

## Switching between Linux and Android

- To Android: write the Android boot image into `boot_a` from either OS:
  - from Linux: `dd if=boot.img of=/dev/disk/by-partlabel/boot_a bs=1M`
  - from Android: `dd if=/data/local/tmp/mu.img of=/dev/block/by-name/boot_a`
  - then reboot. This avoids the unreliable dock fastboot enumeration.
- To Linux: write `uefi-waffle/.work/uefi/Mu-waffle-0.img` (2.1 MB) into
  `boot_a` the same way, then **power off** (`sync; poweroff`) and press
  power.  Do not warm-reboot into UEFI: Mu can assert in
  `ArmCpuDxe`/`CpuExceptionHandlerLib` after a warm reset.  The ESP already
  carries the current Image/DTB.

## Open items

- Calls / SMS not tested on mainline.
- The `oplusstanvbk`-based per-device IMEI is not available (the modem
  reports `IMEI: unknown`), but data works without it on this APN.
- udevd still dies on its own; the watchdog masks it. Root cause not
  found yet (eudev 3.2.15 on kernel 7.3).
