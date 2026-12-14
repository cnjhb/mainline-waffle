# initramfs init script

`init` is the custom busybox init used by the waffle initramfs (USB ACM/NCM
gadget, network command channel, rootfs switch).  The extracted Alpine
rootfs tree used to build `initramfs-v19.cpio.gz` is kept out of git under
`artifacts/initramfs/rootfs-v19/`; the built cpio archives are under
`artifacts/initramfs/`.

To rebuild a cpio archive from the extracted tree:

```sh
cp initramfs/init artifacts/initramfs/rootfs-v19/init
(cd artifacts/initramfs/rootfs-v19 && \
  find . -print0 | cpio --null -ov --format=newc | gzip -9) \
  > artifacts/initramfs/initramfs-v19.cpio.gz
```
