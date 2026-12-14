# Earpiece (听筒) on waffle — top TFA9874, not WCD9395 EAR

Status: **working** (2026-12-12).  The earpiece plays through the top
TFA9874; the WCD9395 EAR output is not wired to it on this board.

## Root cause

The earpiece and the top stereo speaker are the **same physical unit** on
the OnePlus 12 (the top speaker doubles as the receiver).  It is driven by
the TFA9874 at i2c address `0x34` (channel 0 / LEFT).  The bottom speaker
is the TFA9874 at `0x35` (channel 1 / RIGHT).

The WCD9395's `EAR`/`RDAC3`/`RX3` path is a codec feature that the waffle
board does not connect to the earpiece.  All earlier attempts to enable
`RDAC3_MUX`, `EAR_RDAC`, `RX_EAR Mode`, `EAR_PA Volume`, or route
`IN3_EAR <- AUX_OUT` were therefore guaranteed to stay silent: the analog
pin is simply not connected to a speaker.

## Evidence (stock Android configuration)

1. `TheMuppets/proprietary_vendor_oneplus_waffle`,
   `proprietary/odm/etc/mixer_paths.xml`
   <https://github.com/TheMuppets/proprietary_vendor_oneplus_waffle/blob/lineage-24.0/proprietary/odm/etc/mixer_paths.xml>

   The earpiece use case is named `handset` and contains only:

   ```xml
   <path name="handset">
       <ctl name="TFA_CHIP_SELECTOR" value="1" />
       <ctl name="TFA Profile" value="receiver" />
   </path>
   ```

   `EAR_RDAC` and `RX_EAR Mode` appear only in the initial settings, with
   `0` and `OFF`; no playback path ever enables them.  `RDAC3_MUX`, `RX3`
   and `AUX_OUT` are not used at all.

   The same file shows what the WCD9395 is actually for:

   * `headphones`: `RX_MACRO RX0/RX1`, `HPHL/HPHR Compander`,
     `HPHL/HPHR_RDAC`, `HPHL/HPHR Volume` (USB-C analog headset path);
   * `handset-mic`: `ADC1 MUX=CH1_AMIC1`, `ADC4 MUX=CH4_AMIC5`,
     `TX DEC0/1 MUX=SWR_MIC` (built-in analog microphones);
   * `headset-mic`: `AMIC2` (headset microphone).

2. `OnePlus-12-Development/android_kernel_oneplus_sm8650-devicetrees`,
   `qcom/audio/oplus/waffle-22825-audio-pineapple-overlay.dtsi`
   <https://github.com/OnePlus-12-Development/android_kernel_oneplus_sm8650-devicetrees/blob/lineage-23.2/qcom/audio/oplus/waffle-22825-audio-pineapple-overlay.dtsi>

   ```dts
   tfa98xx@34 { tfa_channel = <0>; ... };   /* LEFT  */
   tfa98xx@35 { tfa_channel = <1>; ... };   /* RIGHT */
   ```

   `TFA_CHIP_SELECTOR=1` is `CHIP_SELECTOR_LEFT` in the Oplus TFA driver,
   i.e. channel 0 = `0x34` = the handset/earpiece amp.

3. `qcom/audio/pineapple-audio-overlay.dtsi` still contains
   `"IN3_EAR", "AUX_OUT"` in `qcom,audio-routing`.  That is inherited from
   the Qualcomm reference design; the Android mixer never powers RX3/EAR,
   so it is a dead route on waffle.

4. Live register evidence on the phone (TFA9874 `SYS_CTRL0`):

   | state | 0x34 (top/earpiece) | 0x35 (bottom) |
   |---|---|---|
   | `hw:0,1` playback, speaker mode | `0x0018` (PWDN=0, AMPE=1) | `0x0018` |
   | `hw:0,1` playback, earpiece mode | `0x0018` | `0x0011` (PWDN=1, AMPE=0) |

## Driver change

`sound/soc/codecs/tfa9874.c`:

* the second TFA9874 (`is_second_channel`, i2c `0x35`) is not part of the
  Secondary MI2S DAI link, so it has no card control of its own;
* the primary codec now exposes one extra mixer control:

  ```
  Bottom Speaker Amp Enable      (BOOLEAN, default on)
  ```

  Writing `off` sets `PWDN=1, AMPE=0` on the `0x35` chip, which keeps it
  silent even though it still sees the I2S clocks.  Writing `on` clears
  `PWDN` and re-enables the amplifier;
* the second amp's `AMPE` follows the primary PCM stream: `AMPE=1` while
  playback is active, `AMPE=0` when it stops (the chip stays out of
  power-down).  This keeps the idle state identical to the original driver
  (`0x35 = 0x10`) instead of leaving the amplifier enabled all the time;
* `mute_stream()` and the `PWUP` DAPM event respect the per-amp enable
  state, so a muted amp is not re-enabled by a new playback stream;
* nothing changes for the default path: both amps are enabled and the
  stereo speaker pair behaves exactly as before.

## Userspace

* `/usr/local/sbin/audio-route.sh earpiece` — top amp only, 30 % volume;
* `/usr/local/sbin/audio-route.sh speaker` — both amps, 50 % volume
  (default);
* `/usr/local/sbin/audio-route.sh toggle` — flip between the two;
* `/usr/share/applications/audio-route-toggle.desktop` — Phosh launcher
  for the toggle (the `user` account is in the `audio` group);
* minimal UCM (`/usr/share/alsa/ucm2/Qualcomm/sm8650/MTP/HiFi.conf`) now
  also describes an `Earpiece` device.  The current PipeWire setup uses
  the direct ALSA sink (`50-alsa-speaker.conf`), not UCM, so the script is
  the effective control; the UCM entry documents the same route for tools
  that consume UCM directly.

`audio-start.sh` explicitly selects speaker mode at boot (control `on`).

## Validation

* `amixer -c 0 cget "name=Bottom Speaker Amp Enable"` → `values=on`;
* in earpiece mode the tone is audible from the top/earpiece speaker and
  the bottom speaker is silent (confirmed on hardware);
* switching back with `audio-route.sh speaker` restores the stereo pair.

## Known limitations

* The stock `tfa98xx.cnt` DSP container (including the `receiver` profile)
  is not loaded by the mainline driver.  The earpiece therefore runs with
  the default/speaker tuning, only attenuated through the q6apm volume.
  Loading the receiver profile would be a separate, larger port of the
  Oplus/NXP `tfa98xx-v6` driver.
* In-call (modem voice) audio is a different problem: it needs the q6
  voice-call path and is still missing (the Ace 5 mainline author reports
  the same).  The route above works for media and VoIP playback.
* The UCM `Earpiece` device shares `hw:0,1` with `Speaker`; this is
  intentional (same PCM, bottom amp muted).  The image does not currently
  use UCM (`alsaucm` import fails on the pre-existing SM8650-MTP config even
  without this section), so the UCM entry is reference documentation; the
  direct PipeWire sink plus `audio-route.sh` is the effective path.

## Reproduce

```sh
# build the module
cd ../waffle-kernel
source ../mainline-waffle/scripts/build-env.sh
make O=out ARCH=arm64 LLVM=1 -j8 modules
zstd -f -q -19 out/sound/soc/codecs/snd-soc-tfa9874.ko \
    -o /tmp/opencode/http/snd-soc-tfa9874.ko.zst

# install (on the phone)
M=/usr/lib/modules/$(uname -r)/kernel/sound/soc/codecs/snd-soc-tfa9874.ko.zst
cp /tmp/opencode/http/snd-soc-tfa9874.ko.zst "$M"
cp rootfs-overlay/usr/local/sbin/audio-route.sh /usr/local/sbin/
chmod 755 /usr/local/sbin/audio-route.sh
mkdir -p /usr/share/applications
cp rootfs-overlay/usr/share/applications/audio-route-toggle.desktop \
   /usr/share/applications/
sync
reboot
```

Artifacts of the validated build:

| file | md5 |
|---|---|
| `snd-soc-tfa9874.ko.zst` | `9af27852a6b5a34445efac831056d3bc` |
| `snd-soc-tfa9874.ko` (decompressed) | `74a7dc157bfc89a873c8bf620513b66a` |
