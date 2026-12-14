# 文档索引

按时间顺序的 bring-up / 调试记录。注意：2026-12-15 仓库整理后，生成物路径
（旧文中顶层的 `esp-*.img`、`boot-*.img`、`dl/`、`initramfs-*.cpio.gz` 等）
现在位于 `artifacts/` 下；构建脚本位于 `scripts/`；内核与 UEFI 已拆成独立仓库
`../waffle-kernel/` 和 `../uefi-waffle/`。历史状态文档保留当时的记录，未逐篇改写路径。
原始 QRTR trace 已移出 git（本地在 `artifacts/logs/legacy-docs/`），
三份重复的 WiFi/Modem/NM 验证输出已删并合并引用到 `ath12k-ok-2026-12-11.txt`。

- [reproduce.md](reproduce.md) — 当前复现手册（构建/安装/ESP/rootfs/切换）
- [brick-analysis-2026-12-12.md](brick-analysis-2026-12-12.md) — 变砖根因与教训
- [hardware-inventory-and-gap.md](hardware-inventory-and-gap.md) — 硬件清单与 mainline 差距
- [archive/status-2026-12-08-bringup.md](archive/status-2026-12-08-bringup.md) — 已归档：7.3.8 早期 bring-up
- [status-2026-12-09-night.md](status-2026-12-09-night.md) — 持久 rootfs + telnetd
- [archive/status-2026-12-10.md](archive/status-2026-12-10.md) — 已归档：f2fs/GPU/Phosh/WiFi/UPower/BT 日志
- [status-2026-12-11-wifi.md](status-2026-12-11-wifi.md) — WCN7850/ath12k 调试
- [status-2026-12-11-modem-data.md](status-2026-12-11-modem-data.md) — 移动数据 IPA/rmnet
- [status-2026-12-11-audio.md](status-2026-12-11-audio.md) — AudioReach/TFA9874 扬声器
- [status-2026-12-11-stability.md](status-2026-12-11-stability.md) — 启动耗时/稳定性
- [status-2026-12-12-earpiece.md](status-2026-12-12-earpiece.md) — 听筒路由（top TFA9874 0x34）
- [status-2026-12-12-reboot.md](status-2026-12-12-reboot.md) — IPA shutdown/USB 修复
- [status-2026-12-14-storage.md](status-2026-12-14-storage.md) — 售后后重建 GPT/archroot/ESP
- [status-2026-12-15-openrc.md](status-2026-12-15-openrc.md) — rootfs 启动改回标准 OpenRC
- [../uefi-waffle/docs/uefi-log.md](../uefi-waffle/docs/uefi-log.md) — Mu UEFI 日志与 fdt-merge 修复（在 UEFI 仓库）
- [packages-2026-12-11.txt](packages-2026-12-11.txt) / [apk-world-2026-12-11.txt](apk-world-2026-12-11.txt)
