# OnePlus 12 (waffle / PJD110) Mainline Linux 工作区

目标：在 OnePlus 12（SM8650）上跑 mainline Linux + Alpine/Phosh，并保留
Android 双系统启动能力。

> 当前状态（2026-12-15）：设备已被售后刷回并重刷 LineageOS 17 基线
> （`PJD110_17.0.0.100`，boot header `17.0.0/2026-11`）。新 GPT 布局已建好：
> `userdata`（LineageOS，916.4 GiB）/ `linuxroot`（`/dev/sda15`，16 GiB f2fs，
> LABEL=linuxroot）/ `esp`（`/dev/sda16`，100 MiB vfat，已写入 ESP 镜像）。
> Alpine rootfs 已改为标准 **OpenRC** 服务（`rootfs-overlay/`），但尚未写入
> `linuxroot`；下一步是重建 rootfs 并写入 `sda15`，然后恢复通话/音频调试。

## 仓库结构

已跟踪（源码、配置、文档、脚本、overlay）：

```
README.md
docs/                  状态记录、复现手册、硬件/调试记录（见 docs/README.md）
rootfs-overlay/        Alpine rootfs overlay（Phosh、OpenRC 服务、音频路由等）
scripts/               构建/打包/主机侧调试脚本
firmware/              WiFi / AudioReach 固件（WCN7850 board-2.bin 已打补丁）
fw-extra/              编入内核的 GPU 固件（gen70900）
hardware/              设备树源码/提取结果与 vendor 模块清单
topology/              AudioReach speaker topology 源码与说明
esp-waffle/            ESP 模板（systemd-boot/EFI/loader 配置；大文件忽略）
initramfs/             自定义 initramfs init 脚本与构建说明
toolchain/ccache/bin/  ccache masquerade 符号链接
```

独立仓库（兄弟目录，均各自带 git）：

```
../waffle-kernel/      Linux 内核源码（branch waffle）+ configs/ + patches/ + out/
../uefi-waffle/        Mu UEFI waffle 设备包、资源、补丁、构建/取日志脚本
```

本地未跟踪（已在 `.gitignore`，不会进 git）：

```
artifacts/             构建产物/下载/旧实验（images/ kernels/ initramfs/ abl/ out/ vb/ dl/ legacy/ ...）
esp-waffle/{Image,initramfs.cpio.gz,waffle.dtb}   当前生成物
../waffle-kernel/out/  内核构建输出（独立仓库内忽略）
../uefi-waffle/.work/  Mu_Basecore / EDK2 构建目录（独立仓库内忽略）
```

常用产物位置：

- 当前 ESP 镜像：`artifacts/images/esp-root16g.img`（`root=/dev/sda15`）
- 当前调试 UEFI：`artifacts/uefi/Mu-waffle-0-log-debug-2026-12-12.img`
- 内核 Image/DTB：`../waffle-kernel/out/arch/arm64/boot/Image`、
  `../waffle-kernel/out/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle.dtb`
- 内核配置/补丁：`../waffle-kernel/configs/`、`../waffle-kernel/patches/`
- UEFI 源码/脚本：`../uefi-waffle/`（当前镜像在 `artifacts/uefi/`）
- initramfs：`artifacts/initramfs/initramfs-v19.cpio.gz`
- Android boot：`artifacts/dl/out/boot.img`

## 快速命令

```sh
# 内核构建环境（ccache masquerade）
source scripts/build-env.sh
# 编译内核（默认 KDIR=../waffle-kernel，可用 KDIR=... 覆盖）
scripts/build.sh Image
# 重新生成 ESP（默认 root=/dev/sda15；sudo 会交互询问或使用 SUDO_PASS 环境变量）
scripts/make-esp.sh ../waffle-kernel/out/arch/arm64/boot/Image \
    artifacts/images/esp-root16g.img
# UEFI 构建见 ../uefi-waffle/README.md
# 构建 ABL GKI 镜像（备选启动路线）
scripts/build-abl-images.sh

# rootfs 安装（手机进 Android 且 adb root 可用时）
# 套用 rootfs-overlay 后需确保 user(1000) 属于 video,input,audio,render,seat 组，
# 并安装 busybox-extras（telnetd）和 qbootctl；详见 docs/reproduce.md。
```

完整复现步骤见 `docs/reproduce.md`；历史状态记录见 `docs/README.md`。

## 安全约定（重要）

- **不要使用 `reboot-fastboot.sh`**：OPPO ABL 在本机忽略 misc 里的
  `bootonce-bootloader`，不会进入 fastboot；进入 fastboot 用
  Android `adb reboot bootloader` 或关机后 **音量下 + 电源**。脚本已默认拒绝执行。
- `/etc/init.d/waffle-bootctl` 开机会执行 `qbootctl -m`（不带硬编码槽名，自动判断当前/活动槽：优先 cmdline `androidboot.slot_suffix`，没有则读 GPT active-slot 属性），把当前槽标记为 successful，避免 ABL 重试 7 次后回落 Android。
- **不要在 Linux 里热重启进 Mu UEFI**：部分情况下会在 `ArmCpuDxe` 断言；
  进 Linux 建议 `sync; poweroff` 后按电源键冷启动。
- 不要在已升到 `17.0.0/2026-11` 基线后再刷入旧版 ColorOS 16 包（回滚索引已抬高）。
- 绝不执行 `fastboot flashing lock`；本机 `unlock_ability=0`。
- 不要刷写/清空 `userdata`；操作分区前先备份 GPT。
- 操作 modem EFS 时保持只读（`rmtfs -r -P`），不要暴露 `oplusstanvbk` OEM NV。

## 当前已知状态

- 已打通：UFS/f2fs 持久 rootfs、DRM 面板/触摸、GPU、WiFi（WCN7850）、
  Bluetooth A2DP、PipeWire 扬声器/听筒路由（TFA9874）、Modem 移动数据（IPA/rmnet）。
- 仍在处理：主线通话音频（q6 voice-call path）；根 call/短信、相机、传感器、
  suspend/充电等见 `docs/`。
- 2026-12-15 已把 rootfs 启动改回 OpenRC，删除 `/etc/waffle.start`，
  详见 `docs/status-2026-12-15-openrc.md`。
