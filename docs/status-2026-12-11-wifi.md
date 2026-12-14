# WiFi (WCN7850 / ath12k) — fixed 2026-12-11

`wlan0` works again and coexists with mobile data.  This document records the
three independent problems that had to be fixed, because each one alone still
leaves the card unusable.

## Symptoms

- No `wlan0`; `dmesg` showed:

  ```
  ath12k_wifi7_pci 0000:01:00.0: Host capability request failed, result: 1, err: 90
  ath12k_wifi7_pci 0000:01:00.0: failed to send qmi host cap for device id 0: -22
  ```

- Later (after fixing the host cap): `failed to fetch board data for
  ...subsystem-device=1107...qmi-board-id=255` and then WMI timeouts.
- WiFi had last worked on 12-10; the modem/data work (12-11) introduced a
  kernel change that broke it.

## Root cause 1: QRTR name-service HELLO confuses the WCN7850

The modem work added this to `net/qrtr/ns.c::ctrl_cmd_hello()`: before
announcing the host services, the kernel NS sent a QRTR HELLO to whoever had
just sent a HELLO.  It was needed because the modem drops the HELLO queued at
endpoint-registration time (the firmware is not up yet) and then refuses to
announce its own services until it hears from the host.

That NS-level HELLO has source port 1 (the NS socket), not `QRTR_PORT_CTRL`.
The WCN7850 firmware reacts to it by rejecting the very next QMI host-cap
request with `QMI_ERR_INCOMPATIBLE_STATE` (result 1, err 90).  On 12-10 the
patch did not exist yet, which is why WiFi worked then.

Evidence (`/var/log/qrtr.trace`, tracepoint `qrtr_ns_message`/`server_add`):

```
8.454  new-lookup from 1:16392            (ath12k asking for WLFW)
9.055  hello from 7:-2                    (WCN endpoint HELLO)
9.055  add server [69:101]@[7:1]          (WLFW service, node 7)
9.065  Host capability request failed     (10 ms later, err 90)
```

With the NS HELLO removed, the same boot gets past the host cap and reads
`chip_id 0x2 ... fw_version ...` normally.

**Fix:** do not send an NS-socket HELLO.  Instead, resend the *endpoint-level*
HELLO from the QRTR core, and only when our handshake never completed:

```c
/* net/qrtr/af_qrtr.c */
int qrtr_resend_hello(unsigned int nid)   /* exported */
{
    /* lookup node by nid; if node->hello_sent is already true, return 0 */
    /* otherwise build a HELLO from {local_nid, QRTR_PORT_CTRL} to
       {node->nid, QRTR_PORT_CTRL} and qrtr_node_enqueue() it */
}

/* net/qrtr/ns.c */
static int ctrl_cmd_hello(struct sockaddr_qrtr *sq)
{
    qrtr_resend_hello(sq->sq_node);
    return announce_servers(sq);
}
```

Why this is safe for the modem: `qrtr_node_enqueue()` refuses non-HELLO
packets while `hello_sent` is false, and the HELLO queued at registration is
lost when the modem is not yet booted (the transport error is not `-EAGAIN`,
so it is never retried).  Sending the protocol-correct endpoint HELLO later
flips the gate, so both the modem's service announcements and the host's
tftp/rmtfs announcements go through.  For the WCN the handshake has already
completed (`hello_sent == true`), so no extra packet is sent at all.

Observed after the fix: all 57 modem services are registered (UIM, WDS, DPM,
rmtfs service 21, ...), ModemManager reaches `connected`, and `wlan0` stays up.

## Root cause 2: board-2.bin does not match the reported PCI subsystem ID

Once the host cap passed, ath12k failed to load the board data:

```
chip_id 0x2 chip_family 0x4 board_id 0xff soc_id 0x40170200
failed to fetch board data for bus=pci,vendor=17cb,device=1107,
  subsystem-vendor=17cb,subsystem-device=1107,qmi-chip-id=2,qmi-board-id=255
```

The firmware reports `board_id=0xff` (255, the generic entry).  `board-2.bin`
has an entry that is meant for this hardware, but it is labelled
`subsystem-device=3378` (the OnePlus 12 OEM subsystem ID).  The phone's PCI
config space reports `17cb:1107` because the bootloader does not program the
OEM subsystem ID, so the name lookup cannot match.

Both names have identical length, so the label can be rewritten in place
without touching any container length.  `scripts/patch-ath12k-board.py` does
this:

```
subsystem-device=3378,qmi-chip-id=2,qmi-board-id=255
 -> subsystem-device=1107,qmi-chip-id=2,qmi-board-id=255
```

The patched file is committed under `firmware/ath12k/WCN7850/hw2.0/`
(`board-2.bin`, md5 `61b65e28...`; pristine `board-2.bin.orig`, md5
`6c2c995a...`).

This is a workaround for the missing subsystem ID; the proper fix would be to
program the OEM subsystem ID in UEFI/ABL (or add a DT override to ath12k).

## Root cause 3: c5 firmware is too old for this kernel

The first firmware tried from linux-firmware 20250410
(`WLAN.HMT.1.0.c5-00481-SILICONZ-3`, 2023-12-06) passes the host cap and
loads the board file, but then fails during WMI setup:

```
wmi command 16387 timeout
failed to send WMI_PDEV_SET_PARAM cmd
failed to enable PMF QOS: -11
unable to start hw group
```

That is the known old-firmware/new-driver combination.  The current
linux-firmware main firmware (`WLAN.HMT.1.1.c7-00108-...-UPSTREAM-3`,
2026-03-06) works with the 7.3-rc7 ath12k:

```
chip_id 0x2 chip_family 0x4 board_id 0xff soc_id 0x40170200
fw_version 0x1103006c fw_build_timestamp 2026-03-06 09:10
fw_build_id ...WLAN.HMT.1.1.c7-00108-...-UPSTREAM-3
wlan0: <BROADCAST,MULTICAST,UP,LOWER_UP> ... state UP
```

The firmware files are committed in `firmware/ath12k/WCN7850/hw2.0/`:

| file | md5 |
|---|---|
| `amss.bin` | `ee2f1a64994b2de02b2bc3c4a712b778` |
| `m3.bin` | `88c1590d7203e901b3a1206ef738a604` |
| `board-2.bin` (patched) | `61b65e28274e57f45e4530568dea7a76` |

`amss.bin`/`m3.bin` are from linux-firmware `main` at the time of writing
(version string above).  Select the same tree revision when reproducing.

## WLAN_EN power pulse (pwrseq driver)

`drivers/power/sequencing/pwrseq-qcom-wcn.c` is kept in `GPIOD_ASIS` mode
upstream and never toggles `WLAN_EN`, so on a warm reboot the WCN can keep
running.  We now pulse `wlan-enable` low for 50 ms before asserting it again
in `pwrseq_qcom_wcn_wlan_enable()`.  This runs during the PCIe host init,
before PERST# is deasserted, so the link is not up yet and the reset is safe.
It did not by itself fix the err 90 (that was root cause 1), but it guarantees
a clean chip state on every boot.

## Verification (2026-12-11)

```
$ nmcli device
wlan0     wifi  connected     CMCC-503
qrtr0     gsm   connected     cbnet
qmapmux0.0 rmnet unmanaged    --

$ ip -4 addr show qmapmux0.0
inet 10.2.174.138/30 ...

$ ip route
default via 192.168.1.1 dev wlan0 proto dhcp metric 600
default via 10.2.174.137 dev qmapmux0.0 proto static metric 700
default via 10.0.0.1 dev usb0 metric 1000

$ ping -c2 -I qmapmux0.0 223.5.5.5
2 packets transmitted, 2 packets received, 0% packet loss
```

`mmcli -m 0` shows `state: connected`, `packet service state: attached`,
`primary sim path: .../SIM/1`, signal 96-100%.

Evidence file: `docs/ath12k-ok-2026-12-11.txt` (ath12k + nmcli + mmcli output).

## Known issues

- Warm reboot into Mu UEFI can assert in `ArmCpuDxe`/`CpuExceptionHandlerLib`;
  use `sync; poweroff` and press power instead (details in
  `docs/status-2026-12-11-stability.md`).
- `mmcli` still reports `lock: sim-pin2`, but data works; this matches the
  previous behaviour.
- IMEI still `unknown` (static NV intentionally not served).
- The QRTR trace capture in `/etc/waffle.start` is a temporary debugging aid
  (`/var/log/qrtr.trace`); it can be removed once the modem work is closed.
