#!/bin/sh
# Dump the modem EFS/NV partitions into the rmtfs directory backend so the
# modem can find the OnePlus-named OEM NV partitions (oplusstanvbk/oplusdycnvbk).
D=/var/lib/rmtfs
P=/dev/disk/by-partlabel

mkdir -p "$D"
for pair in "modemst1 modem_fs1" "modemst2 modem_fs2" "fsc modem_fsc" \
            "fsg modem_fsg" "oplusstanvbk_a oem_stanvbk" "oplusdycnvbk oem_dycnvbk"; do
  set -- $pair
  if [ ! -s "$D/$2" ]; then
    echo "dumping $1 -> $2"
    cat "$P/$1" > "$D/$2" || echo "FAILED $1"
  else
    echo "keeping existing $2"
  fi
done
sync
ls -l "$D"
