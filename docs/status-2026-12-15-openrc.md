# 2026-12-15: rootfs 启动改回标准 OpenRC

之前为了 bring-up，Alpine rootfs 在 `/etc/inittab` 里用
`::sysinit:/bin/sh /etc/waffle.start` 绕过 OpenRC，所有服务都由
`waffle.start` 手动后台启动。这次全部改为 OpenRC 服务，`waffle.start`
已从 overlay 删除。

## 服务划分

| 原脚本/位置 | 新位置 | runlevel | 说明 |
|---|---|---|---|
| `waffle.start` 挂载/udev | 标准 OpenRC `devfs` `sysfs` `procfs` `modules` `udev` `udev-trigger` `udev-settle` | sysinit | 不再手动 mount/启动 udevd |
| `waffle.start` qbootctl | `/etc/init.d/waffle-bootctl` | boot | udev 就绪后执行 `qbootctl -m a`，标记 A 槽 successful，日志 `/var/log/qbootctl.log` |
| `waffle.start` 早期硬件 | `/etc/init.d/waffle-early` | boot | dbus helper 权限、ADSP、PCIe ASPM、`pci-pwrctrl-pwrseq`、`ipa`/`rmnet`、清理残留 `/run` |
| `waffle.start` 显示修复 | `/etc/init.d/waffle-panel` | boot | fb0 blank/unblank + 亮度 2000 |
| `waffle.start` USB gadget | `/etc/init.d/waffle-usb` | boot | ACM+NCM、usb0 10.0.0.2/24、route metric 1000、telnetd |
| `waffle.start` udev 看门狗 | `/etc/init.d/waffle-udev-watchdog` | boot | udevd 挂掉时重启并重发 net uevent |
| `bt-audio-start.sh` | `/etc/init.d/waffle-bt` | default | `qcom_geni_serial`/`hci_uart`、hci0、`btmgmt public-addr`、bluetoothd 重试、用户 PipeWire 会话 |
| `audio-start.sh` | `/etc/init.d/waffle-audio` | default | 等 q6apm SPF ready、加载音频/TFA 模块、mixer route、重启 PipeWire |
| `modem-start.sh` | `/etc/init.d/waffle-modem` + 标准 `tqftpserv`/`rmtfs`/`modemmanager` | default | 标准服务起 tqftpserv/rmtfs；worker 等 MPSS、做 sim-primary，再 `rc-service modemmanager start`，最后重试 cbnet |
| `waffle.start` dbus/upower/NM/wpa | 标准 `dbus` `polkit` `upowerd` `wpa_supplicant` `networkmanager` | default | `wpa_supplicant` 配 `-u`；NM 配置 `usb0` unmanaged |
| `waffle.start` Phosh/seatd | 标准 `seatd` + `/etc/init.d/waffle-phosh` | default | Phosh 仍以 `user` 启动 |

## 其他改动

- 删除 `rootfs-overlay/etc/waffle.start` 及
  `/usr/local/sbin/{bt-audio,audio,modem}-start.sh`；
- 新增 `/usr/local/bin/start-audio.sh`（原来由 bt 脚本运行时生成）；
- `rootfs-overlay/etc/inittab` 使用 Alpine 标准 OpenRC 三行：
  `openrc sysinit` / `openrc boot` / `openrc wait default`，保留
  `ttyGS0::respawn:/bin/sh -i` 和六个 getty；
- `rootfs-overlay/etc/fstab` 挂载 `tmpfs /tmp`；
- `/etc/conf.d/udev-settle` 设 `udev_settle_timeout=3`，避免 udevd 异常时卡 120 秒；
- `/etc/NetworkManager/conf.d/99-usb0-unmanaged.conf` 补进 overlay；
- `waffle.start` 原来的每 5 秒 `dmesg + sync` 心跳已去掉（日常使用减少 UFS 写入）；
- `user`（uid 1000）需加入 `video,input,audio,render,seat` 组（标准 `seatd`
  服务使用 `-g seat`）。

## 安装提醒

重建 rootfs 时按 `docs/reproduce.md` 套整个 `rootfs-overlay/`。另外
telnetd 需要 `busybox-extras`，qbootctl 需要 `qbootctl`（旧 rootfs 是手动
装的，不在 `docs/packages-2026-12-11.txt` 里）；新 rootfs 建议直接
`apk add busybox-extras qbootctl`。
