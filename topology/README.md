# Waffle topology (secondary MI2S on SD1)

The working speaker topology is generated from
[linux-msm/audioreach-topology](https://github.com/linux-msm/audioreach-topology)
commit `592149f12d16` (2026-11-27), file `sm8550/SM8650-WAFFLE.m4`.

One line differs from the upstream/WAFFLE source: the secondary MI2S data
line.  The OnePlus 12 TFA9874 amplifiers take their DIN from **I2S1 SD1**,
not SD0:

```
sm8550/SM8650-WAFFLE.m4:63
- LPAIF_INTF_TYPE_LPAIF, I2S_INTF_TYPE_SECONDARY, SD_LINE_IDX_I2S_SD0, ...
+ LPAIF_INTF_TYPE_LPAIF, I2S_INTF_TYPE_SECONDARY, SD_LINE_IDX_I2S_SD1, ...
```

With SD0 the card/PCM/TFA all look healthy (TDM enabled, clocks stable,
amplifier enabled) but there is no audio, because the data line is silent.

## Build

From the audioreach-topology checkout:

```sh
cd audioreach-topology
m4 -I . -I . sm8550/SM8650-WAFFLE.m4 > /tmp/SM8650-MTP.conf
alsatplg -c /tmp/SM8650-MTP.conf -o /tmp/SM8650-MTP-tplg.bin
```

`SM8650-MTP.conf` is the expanded text form; `alsatplg` prints a few
"undefined sink widget/stream" warnings for the WSA/codec-DMA routes, which
are expected and do not affect the MI2S backend.

Expected binaries:

| data line | md5 |
|---|---|
| SD0 (upstream) | `67b9cbc5b624ba4aa5e943a491a291d2` |
| **SD1 (this phone)** | `03cc61cc863eec9ea25ba9b582a632eb` |

Install the SD1 build as:

```sh
cp SM8650-MTP-tplg.bin /usr/lib/firmware/qcom/sm8650/SM8650-MTP-tplg.bin
```

A copy is committed at `../firmware/qcom/sm8650/SM8650-MTP-tplg.bin`.
The modified `.m4` is at `SM8650-WAFFLE-SD1.m4`.
