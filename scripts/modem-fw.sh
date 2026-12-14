#!/bin/sh
# Copy the whole DSP/modem firmware stack from the phone's own modem_a
# partition into the mainline firmware directory used by qcom_q6v5_pas,
# tqftpserv and the ipa driver.  Nothing is downloaded.
set -x
FW=/usr/lib/firmware/qcom/sm8650
SRC=/mnt/modem/image

mkdir -p "$FW"

# MPSS (modem) firmware: split mdt + bNN segments
cp -f "$SRC"/modem.mdt "$FW"/ || exit 1
cp -f "$SRC"/modem.b[0-9][0-9] "$FW"/ || exit 1
cp -f "$SRC"/modem_dtb.mdt "$SRC"/modem_dtb.b[0-9][0-9] "$FW"/ || exit 1

# IPA firmware
cp -f "$SRC"/ipa_fws.mdt "$SRC"/ipa_fws.b[0-9][0-9] "$FW"/ || exit 1

# ADSP / CDSP firmware (display/audio/sensors and compute DSPs)
cp -f "$SRC"/adsp.mdt "$FW"/ || exit 1
cp -f "$SRC"/adsp.b[0-9][0-9] "$FW"/ || exit 1
cp -f "$SRC"/adsp_dtb.mdt "$SRC"/adsp_dtb.b[0-9][0-9] "$FW"/ || exit 1
cp -f "$SRC"/cdsp.mdt "$FW"/ || exit 1
cp -f "$SRC"/cdsp.b[0-9][0-9] "$FW"/ || exit 1
cp -f "$SRC"/cdsp_dtb.mdt "$SRC"/cdsp_dtb.b[0-9][0-9] "$FW"/ || exit 1

# Modem side-loaded files (tqftpserv) and OEM json
cp -af "$SRC"/modem_pr "$SRC"/modem_oem "$FW"/ || exit 1
cp -f "$SRC"/modemr.jsn "$FW"/ 2>/dev/null

sync
echo "=== copy done ==="
ls -l "$FW"/modem.mdt "$FW"/modem_dtb.mdt "$FW"/ipa_fws.mdt \
      "$FW"/adsp.mdt "$FW"/adsp_dtb.mdt "$FW"/cdsp.mdt "$FW"/cdsp_dtb.mdt
du -sh "$FW"
