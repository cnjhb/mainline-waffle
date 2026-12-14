# Audio (speaker) — working 2026-12-11

The bottom speaker works through ALSA and PipeWire.  This document records
the hardware path, the three independent blockers, and how to reproduce the
working setup.

> **2026-12-12 update:** the earpiece is *not* on the WCD9395.  It is the
> top TFA9874 (`0x34`, channel 0/LEFT) and is now working; see
> `docs/status-2026-12-12-earpiece.md`.  The WCD9395 handles USB-C headsets
> and the analog microphones only.

## Hardware

- Two NXP **TFA9874** mono amplifiers on `i2c_hub_7` (`i2c@99c000`):
  `tfa98xx@34` and `tfa98xx@35`, reset GPIOs 173/178, supply L15B (1.8 V).
  The right one is the "second channel" amp (`is_second_channel`).
- They hang off the **secondary MI2S** (`i2s1`): SCK gpio121, WS gpio123,
  data0 gpio122, data1 gpio124 (matches the stock DT exactly).
- The TFA DIN is wired to **I2S1 SD1** (gpio124), not SD0.
- The earpiece is the **top** TFA9874 (`0x34`, channel 0/LEFT); the bottom
  is `0x35` (channel 1/RIGHT).  The WCD9395 is the USB-C headset and
  microphone codec, not the earpiece speaker (see
  `docs/status-2026-12-12-earpiece.md`).

## Kernel side

- `sound/soc/codecs/tfa9874.c`: our port of the NXP TFA9872/TFA9874 driver.
  The DAPM route does not power the `PWUP` widget by itself, but the DAI
  `mute_stream` callback sets `AMPE`, which is enough.  The driver has two
  debug prints (`PWUP event`, `mute=...`) currently kept for diagnostics.
- DTS `sec-mi2s-dai-link` lists only `tfa_left`.  Listing both codecs in one
  link produced `PWUP/Speaker widget overwritten` and did not work; the right
  amp is configured over I2C as the second channel.
- The status registers confirm the working state (TFA9874 uses big-endian
  16-bit registers; `i2cget ... w` prints them byte-swapped):

  | reg | read | meaning |
  |---|---|---|
  | 0x10 | 0x9700 | TDMERR=0, NOCLK sticky (was lost before playback) |
  | 0x11 | 0xc0e2 | CLKS=1, PLLS=1, SWS=1, AMPS=1 |
  | 0x20 | 0x9008 | TDME=1 (TDM interface enabled) |
  | 0x21 | 0xf1c0 | TDMSLOTS=1, TDMSLLN=15 |
  | 0x22 | 0x3c04 | TDMSSIZE=15 |
  | 0x23 | 0x0100 | TDMSPKE=1 |

## Blocker 1: ADSP AudioReach SPF is late

`qcom-apm gprsvc:service:2:1: SPF not ready` appears around 11 s.  `q6apm`
only waits 5 s (`Q6APM_SPF_READY_MS`) and then registers the component
anyway.  The first machine-driver probe then fails with
`Audio Start: Buffer Allocation failed rc = -110` and poisons the q6apm
state; later reloads fail with `DSP error 1 / -22`.

A **first** load after the SPF is ready works (card + PCMs are created).
The distinction is the first load: a failed early probe poisons q6apm, not
the DTB.  Originally we used a conservative fixed wait of ~125 s, which made
it look like the SPF took that long.

**Fixed (2026-12-11):** `q6apm` now exposes
`/sys/kernel/debug/q6apm_spf_ready` (wraps the exported
`q6apm_is_adsp_ready()`), and `audio-start.sh` polls it, loading the card
exactly once when it reads 1.  Measured on a cold boot:

```
audio-start at 10.83 s
waiting for SPF ready at 10.83 s
SPF ready at 18.10 s (poll 1)
loading audio at 18.10 s
card: 0 [SM8650MTP]: sm8650 - SM8650-MTP
audio-start done at 22.25 s
```

So audio is ready at ~22 s, not ~2 minutes.  q6apm still logs `SPF not ready`
at ~11 s (its own 5 s wait), but that is harmless as long as the machine
driver's first probe happens after the readiness check.

## Blocker 2: wrong MI2S data line (SD0 vs SD1)

With the upstream WAFFLE topology (`SD_LINE_IDX_I2S_SD0`) everything looks
healthy: TDM enabled, clocks stable, amplifier enabled, no TDM error, PCM
runs for 5 s per period, TFA `mute=0/1` callbacks fire — but the speaker is
silent.  The TFA DIN is on **SD1**, so the SoC clocks were present but the
data line was not.

The working topology changes line 63 of `SM8650-WAFFLE.m4` to
`SD_LINE_IDX_I2S_SD1` and is committed as
`topology/SM8650-WAFFLE-SD1.m4` / `firmware/qcom/sm8650/SM8650-MTP-tplg.bin`
(md5 `03cc61cc...`).  See `topology/README.md` for the build commands.

## Blocker 3: PipeWire/ACP profile

PipeWire's ACP only offered an `off` profile for the card.  The stock
`SM8650-MTP` UCM describes a WSA8845 SoundWire speaker and its include tree
cannot be imported (`failed to import SM8650-MTP use case configuration -2`).
A minimal UCM was added but this ALSA/PipeWire version still does not load
it; UCM is therefore not used.

Instead, expose the working PCM directly as a PipeWire sink:

`/etc/pipewire/pipewire.conf.d/50-alsa-speaker.conf`

```
context.objects = [
    {   factory = adapter
        args = {
            factory.name     = api.alsa.pcm.sink
            node.name        = "alsa_speaker"
            node.description = "TFA9874 Speaker"
            media.class      = "Audio/Sink"
            api.alsa.path    = "hw:0,1"
            audio.format     = "S16LE"
            audio.rate       = 48000
            audio.channels   = 2
            audio.position   = [ FL FR ]
        }
    }
]
```

`audio-start.sh` starts this only after the card exists (it restarts
PipeWire, which was started early for Bluetooth).  The mixer route
`SECONDARY_MI2S_RX Audio Mixer MultiMedia2` is set on and the ALSA stream
volume is set to 50%; PipeWire's sink volume is set to 60%.

## Verification

```
$ cat /proc/asound/cards
 0 [SM8650MTP]: sm8650 - SM8650-MTP

$ wpctl status
 Sinks:
  * 30. TFA9874 Speaker  [vol: 0.60]

$ speaker-test -D pulse -c2 -t sine -l1   # as user 1000
Time per period = 5.18
```

Sound was confirmed audibly (even at 100 % during the bring-up test; the
default is now limited to 50 % ALSA x 60 % PipeWire).

## Files

| path | purpose |
|---|---|
| `topology/SM8650-WAFFLE-SD1.m4` | topology source with SD1 |
| `topology/README.md` | build/install instructions |
| `firmware/qcom/sm8650/SM8650-MTP-tplg.bin` | built SD1 topology |
| `rootfs-overlay/usr/local/sbin/audio-start.sh` | delayed load + route + PipeWire restart |
| `rootfs-overlay/etc/pipewire/pipewire.conf.d/50-alsa-speaker.conf` | direct ALSA sink |
| `rootfs-overlay/usr/share/alsa/ucm2/Qualcomm/sm8650/MTP/` | minimal UCM (currently unused) |
| `rootfs-overlay/usr/local/sbin/bt-audio-start.sh` | Bluetooth/PipeWire early start |

## WCD9395 USB-C headset / microphones (working)

The WCD9395 on SoundWire is the codec for the USB-C analog headset and the
built-in analog microphones.  It is **not** connected to the earpiece: the
earpiece is the top TFA9874 (see `docs/status-2026-12-12-earpiece.md`).

- Kernel: `CONFIG_SND_SOC_WCD939X_SDW=m`; `snd-soc-wcd939x.ko` and
  `snd-soc-wcd939x-sdw.ko` built and installed on the phone.
- DTS: `wcd939x` codec node (compatible `qcom,wcd9395-codec`,
  `reset-gpios` = TLMM 107 active-low, L15B/BOB1 supplies), `swr1` RX slave
  (`reg = <0 4>`, rx-port-mapping `<1 2 3 4 5 9>`), `swr2` TX slave
  (`reg = <0 3>`, tx-port-mapping `<2 2 3 4>`), `wcd-playback-dai-link`
  (`RX_CODEC_DMA_RX_0`) and `wcd-capture-dai-link` (`TX_CODEC_DMA_TX_3`).
  The card routing still contains `"IN3_EAR", "AUX_OUT"` from the Qualcomm
  reference design; it is not used on waffle (the Android mixer never
  powers RX3/EAR either).
- `audio-start.sh` loads `snd-soc-wcd939x-sdw` before the machine driver.
- ESP42 (new DTB + q6apm probe Image) is flashed.

Boot test plan:

```sh
ls /sys/bus/soundwire/devices          # expect RX/TX WCD slaves
dmesg | grep -i wcd
cat /proc/asound/cards                 # card must still register
# Earpiece (top TFA9874, not WCD):
/usr/local/sbin/audio-route.sh earpiece
# back to the stereo speaker pair:
/usr/local/sbin/audio-route.sh speaker
```

If the card fails to register with the WCD links, flash
`esp-recovery41.img` (speaker-only, known good) to get audio back.

## Known issues / next steps

- `audio-start.sh` polls `q6apm_spf_ready`; the old 125 s fallback remains
  only for kernels without the debugfs probe.  Audio is ready at ~22 s.
- TFA channel mapping is now known: `0x34` = channel 0/LEFT = top/earpiece,
  `0x35` = channel 1/RIGHT = bottom.  The `Bottom Speaker Amp Enable`
  control powers the bottom amp down for the earpiece route.
- WCD9395 headset/microphone paths work; the earpiece is **not** on the WCD
  (see `docs/status-2026-12-12-earpiece.md`), so the old staged EAR plan is
  obsolete.
- The TFA driver still has diagnostic `pr_info`/`dev_info` prints; they can
  be lowered to `dev_dbg`.
- UCM is not used (and the import currently fails); the direct PipeWire sink
  plus `audio-route.sh` is the working integration.
