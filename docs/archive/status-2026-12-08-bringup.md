# waffle mainline 7.3.8 bring-up — 状态记录 (2026-12-08 深夜)

## 目标
OnePlus 12 (waffle, SM8650) 跑 mainline Linux，目前处于 bring-up 阶段。
手机日常仍用 Android（b 槽），mainline 全部通过 UEFI + `fastboot boot` 内存运行，不刷 boot 分区。

## 已打通的启动链
```
PBL → XBL → ABL → [fastboot boot] Mu-Silicium UEFI (内存)
  → BDS → recovery_a (FAT32 ESP, label ESP)
  → systemd-boot → arch.conf (devicetree /waffle.dtb)
  → Image (EFI stub, 无内置 DTB) + initramfs
```
- UEFI 镜像：`uefi-waffle/.work/uefi/Mu-waffle-0.img`（DEBUG 版，带 log-to-esp）
  - release 备份：`Mu-waffle-0-release.img`
- ESP 镜像：`esp-recovery*.img`，最新 `esp-recovery15.img`
  - 写入方式：adb push + `dd of=/dev/block/by-name/recovery_a`
  - recovery_a 原始备份：`recovery_a-backup.img`（sha256 0b33e74a…）
- ESP 布局：`/Image`、`/initramfs.cpio.gz`、`/waffle.dtb`、`/EFI/BOOT/BOOTAA64.EFI`(fdt-merge)、
  `/EFI/systemd/systemd-bootaa64.efi`、`/loader/{loader.conf,entries/arch.conf}`

## 内核配置关键项（均已从 Image 用 extract-ikconfig 验证）
| 配置 | 值 | 原因 |
|---|---|---|
| CONFIG_NUMA | off | 无 NUMA 拓扑，开着会在 build_all_zonelists 空指针崩 |
| DRM | y | 让 PHY_QCOM_QMP_COMBO 可以内置 |
| SCSI_UFS_QCOM | y | 内核能看到 UFS（sda=1TB userdata 等） |
| PHY_SNPS_EUSB2 | y | USB2 HS PHY，dwc3 才能 probe |
| PHY_QCOM_QMP_COMBO | y | USB3/DP combo PHY，dwc3 需要 |
| INTERCONNECT_QCOM_OSM_L3 | y | epss_l3 icc provider，cpufreq 依赖，内置后 deferred 清空 |

DTB 侧改动（`kernel-7.3-build/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle.dts`）：
- `&{/timer} { clock-frequency = <19200000>; }`（Mu 不设置 CNTFRQ_EL0，否则 time_init panic）
- `&pcie0 { status = "disabled"; }`（PCIe 重试阻塞 sync_state，曾导致 ~50s 延迟 + RCU stall）
- `&adreno_smmu { status = "disabled"; }`（探测 -110 拖慢启动）
- 内存节点沿用 bootloader 提供的真实 map

## 当前可用功能
- 内核起来，initramfs shell，USB ACM 控制台（`/dev/ttyACM0`，双向）
- UFS 识别（sda 1.02TB / sdb 8MB / sde 4.15GB …），ESP 为 `/dev/sde28`
- efifb 控制台 1440×3168（UEFI framebuffer）
- cpufreq 正常（`scaling_cur_freq = 2265600`），`/sys/kernel/debug/devices_deferred` 为空

## 已知问题（按优先级）
1. **UFS 写/FAT 挂载会卡死**（D 状态）：init 里 mount vfat rw + sync 曾卡数分钟；导致 ESP 落盘方案不可用。
   这是必须修的基础问题（否则没有持久存储）。
2. **启动时间不稳定**：init 的 kernel uptime 观察到 18.9s / 48.2s / 61.2s 三种。
   ESP15 的 `dmesg tail` 显示：34.6s → 56.2s 几乎全在 `sync_state() pending due to
   a90000.spi / a98000.i2c`（fw_devlink 等 GENI 串行引擎的消费者），每条约 0.25s。
   **验证方法（不用重编）**：cmdline 加 `fw_devlink=off` 或 `deferred_probe_timeout=1`，看 uptime 是否稳定在 ~19s。
3. **屏幕日志在 fbcon 接管后冻结**：arm-smmu 接管时打断 bootloader 的 DPU 扫描
   （`context fault … cb=10`, iova 落在 efifb 区域），屏幕停在
   `switching to colour frame buffer device`。串口是可靠通道。
4. **DRM/DPU/DSI/panel(AA545) 未绑定**；combo PHY 的 aux_bridge 报 -ENODEV。
5. **USB ACM 交互不稳**：关闭 host 侧端口会给 tty 发 SIGHUP；v7 已改 respawn shell + 忽略 HUP，
   但 line editor 仍会偶发把输入拼坏（raw 模式，行结束符是 `\r`）。
6. kmemleak?（未查）GPU SMMU/PCIe 暂时禁用，WiFi（PCIe 1c00000）随之不可用。

## 工具箱
- `make-esp.sh <Image> <out.img> "<cmdline>"`：生成 100MB FAT32 ESP（自动改 arch.conf）
- `ttycmd.sh 'command' [secs]`：慢速逐字符通过 /dev/ttyACM0 发命令（行尾 `\r`）
- `build.sh Image` / `make O=out dtbs`
- `kernel-7.3.config`：保存的 .config（NUMA off 版本，注意后来又有增量修改）

## 下一步（明天）
1. 抓 ESP15 之后：cmdline 加 `fw_devlink=off`（或 `deferred_probe_timeout=1`）验证启动时间能否稳定到 ~19s
2. 修 UFS 写入挂死（这是根节点问题）
3. 搭 **USB NCM 网络 + kexec**：
   - 手机侧 `10.0.0.2`，host `10.0.0.1`；`wget` 新 Image
   - 需要静态 aarch64 kexec-tools（host 没有）
   - `kexec -l Image --dtb=/sys/firmware/fdt 的 dump --initrd=…` 然后 `kexec -e`
   - 注意：非 EFI 启动 → 无 EFI runtime、无 efifb 屏幕日志；硬挂仍需长按
4. 然后：DRM 显示（panel AA545）、rootfs（NFS root 优先，其次 recovery_b 100MB 最小 Alpine）

## 关键事实备忘
- fastboot 组合键：**Power + Volume Down**
- UEFI 里 USB 不一定枚举；BDS 默认自动 boot Internal Storage
- 串口出现时间等于 kernel 到 init 的时间 + 枚举时间；init 早则串口早
- `reboot -f` 从 mainline 可以正常回 Android（PSCI reset）
- Android 侧 adb 通常 15–60s 内出现；`adb root` 后 dd 写 recovery_a 是安全的
- 手机型号/系统：OnePlus 12 PJD110，LineageOS 24.0（Android 17），活动槽 b

---

# 后续进展（2026-12-09 凌晨）

## kexec 自动迭代（已跑通）
```
./kexec-loop.sh <Image> <initramfs.cpio.gz>
```
流程：确认 ACM → 配 host 10.0.0.1/24 → 起 HTTP(0.0.0.0:8000) → 串口发
`wget kexec.sh; sh kexec.sh` → 等 gadget 断开/重连 → 校验新 cmdline。

单轮约 2–4 分钟（其中 25s 是串口读窗口，可优化），**完全无人工操作**。

kexec 命令（手机侧）：
```
wget -O /tmp/Image http://10.0.0.1:8000/Image
wget -O /tmp/ir.gz http://10.0.0.1:8000/initramfs.cpio.gz
cat /sys/firmware/fdt > /tmp/live.dtb
kexec -l /tmp/Image --initrd=/tmp/ir.gz --dtb=/tmp/live.dtb \
  --command-line="console=tty0 ignore_loglevel loglevel=8 panic=5"
kexec -e
```
注意：
- kexec 后是**非 EFI 启动**：无 efifb/RTC/EFI 变量，屏幕黑是正常现象
- cmdline **不要**加 `console=ttyGS0`：该 tty 会把内核输出回灌成输入，把 shell 弄成 PS2
- `/tmp/live.dtb` 来自 `/sys/firmware/fdt`（带 UEFI 合并属性），可用

## 串口被 ModemManager 抢
主机 Gentoo/OpenRC 上 ModemManager（DBus 激活，杀不掉）会向 ttyACM 发 `AT`。
解决：`/etc/udev/rules.d/99-waffle-acm.rules`
```
SUBSYSTEM=="tty", SUBSYSTEMS=="usb", ATTRS{idVendor}=="1d6b", ATTRS{idProduct}=="0104", ENV{ID_MM_DEVICE_IGNORE}="1"
```
加载后用 `udevadm trigger --action=change --sysname-match=ttyACM0` 让已枚举设备重新评估。
规则生效后串口 shell 稳定。

## FAT/ESP 挂载限制（更正之前的误判）
ESP 用 `mkfs.vfat`（512 字节逻辑扇区）创建，而 UFS LUN 逻辑块为 4096：
`fat_fill_super()` 直接拒绝 → `logical sector size too small for device (logical sector size = 512)`，返回 EIO。
- 裸块读写完全正常（20MB @ 33MB/s），**不是 UFS 写坏**
- 之前在 shell 里看到的 “WOK” 是 `;` 串联的假象，挂载其实失败过
- 结论：ESP 从内核里挂不上；ESP 落盘日志方案要么重建镜像 `mkfs.vfat -S 4096`（需验证 UEFI 是否支持），要么走网络
- kexec 不依赖挂载：Image/initramfs 直接下载到 tmpfs

## 启动时间（关掉未用子系统后）
DTB 里禁用 `mdss/iris/camss/ipa/remoteproc_{mpss,adsp,cdsp}/crypto` 后：
- init 时 uptime ≈ **25s**（之前 35.7 / 47 / 61s）
- GENI i2c/spi、GPI DMA、OSM L3 已内置，cpufreq 正常
- 剩余 `sync_state() pending` 属于未启用的子系统，暂不处理

## 固件/镜像清单（最新）
- ESP：`esp-recovery20.img`（kexec 前的 UEFI 启动用；写入 recovery_a）
- Kernel：`Image-nobuiltin-v5`（GPI DMA/GENI/OSM_L3/PHY/UFS/DRM）
- initramfs：`initramfs-v11.cpio.gz`（ACM+NCM、UDC 等待、respawn shell、kexec 依赖库）
- UEFI：`uefi-waffle/.work/uefi/Mu-waffle-0.img`（DEBUG + log-to-esp）

## 下一步
1. 用 kexec 循环加速迭代（已完成基础设施）
2. 显示：写 `panel-boe-aa545.c`（参考 `ace5-patches/linux/.../panel-boe-aa577.c`），
   初始化序列取自 `hardware/waffle-patched.dts` 的 `AA545_P_3_A0005_dsc_cmd` 节点
3. 可选：modem/SMS（remoteproc_mpss + QRTR/QMI + ModemManager），语音 VoLTE 不可行

---

# 显示 bring-up 进展（2026-12-09 00:40）

## 已完成
- 写了 `drivers/gpu/drm/panel/panel-boe-aa545.c`：
  - 初始化/关机序列直接从 vendor DTB 的 `timing@wqhd_sdc_120` 解析成原始包序列，
    驱动运行时按 7 字节包头（type/last/vc/ack/wait_lo/wait_hi/len）逐包发送
  - 模式：1440x3168 @120Hz，porches 64/8/50、16/4/12，clock 599808 kHz
  - DSC：2 slice × 720x22，8bpp / 10bpc，DSC 1.1，block prediction
  - 采用 mainline 7.3 新 panel API：`devm_drm_panel_alloc()`，`drm_panel_add()` 返回 void
- Kconfig/Makefile 已加 `DRM_PANEL_BOE_AA545`
- 为把 `DRM_MSM`/panel 编成内置，需要把这些依赖也改成 =y：
  `QCOM_LLCC`、`BACKLIGHT_CLASS_DEVICE`、`DRM_DISPLAY_HELPER`；`QCOM_OCMEM` 要 =n
- 新内核 `Image-panel-v1`、新 DTB `waffle-panel-v2.dtb`、ESP21 已生成

## 关键发现：kexec 的 `--dtb` 被忽略
- `kexec -l ... --dtb=/tmp/dtb` 返回 LOAD=0，但新内核的
  `/sys/firmware/fdt` 仍是旧 DTB（无自定义 marker，panel 仍是 aa577）
- 结论：这套 kexec-tools 2.0.32 在这台机器上不采用 `--dtb`，实际沿用
  当前 live DTB
- 应对：先用 **UEFI 启动一次**（ESP 里的 `/waffle.dtb` 由 systemd-boot 的
  `devicetree` 交付）把 live DTB 换成新的；之后 kexec 就会继承正确 DTB

## 当前卡点：msm-mdss probe -110
带新 DTB 的 UEFI 启动后：
```
msm-mdss ae00000.display-subsystem: deferred probe timeout, ignoring dependency
msm-mdss ae00000.display-subsystem: probe with driver msm-mdss failed with error -110
```
- DT 确认正确：`panel-v2` marker、`boe,aa545`、mdss `status = "okay"` 都在
- `/dev/fb0` 存在（efifb），`/sys/class/drm` 只有 version → DRM 没起来
- `mdss_probe()` → `msm_mdss_init()` → `qcom_ubwc_config_get_data()`
  会从 SMEM 读 DRAM HBB 数据；SMEM 未就绪时返回 `-EPROBE_DEFER`，
  结合 fw_devlink 的 deferred timeout，怀疑最终 -110 来自 UBWC/HBB 路径
- 下一步需要：抓 `dmesg | grep -iE 'ubwc|hbb|smem'`；如果确认，
  可让 `ubwc_config.c` 在 HBB 不可用时回退到 DT 匹配数据（HBB 是可选信息）

## 串口控制通道的教训
- 每次命令前发 EOF 重置 shell 的做法，会在 shell 死亡/重生之间形成
  “新 shell 立刻读到 EOF 又退出”的循环，导致串口静默但 gadget 仍在
- 建议改为**网络命令通道**：init 里循环从 `http://10.0.0.1:8000/cmd.sh`
  拉脚本执行，输出通过 `nc` 回传；彻底摆脱交互式串口

---

# 方向调整（2026-12-09 01:00）：采用社区已验证的 waffle mainline

## 参考仓库
https://github.com/advokat11/oneplus12-arch-mainline
（OnePlus 12 / waffle，mainline 7.3-rc7 + Arch rootfs；显示 1440x3168@120Hz 已工作）

可复用的东西：
- `kernel/0001..0004`（git am）：caihong DT、SM8650 SoC 补丁、waffle DT + 面板驱动、触摸
- `kernel/0005..0006`（git apply）：相机 / CAMSS C-PHY（暂时不用）
- `kernel/waffle_defconfig`：他们验证过的配置
- `drivers/gpu/drm/panel/panel-oneplus-waffle.c`：AA545 P3 驱动（514 行）
  - PPS 通过 vendor 寄存器 0x81 发送，用 `drm_dsc_pps_payload_pack()` 从
    `drm_dsc_config` 打包，保证 DPU 编码端与面板解码端一致
  - 模式 clock = 1562 * 3200 * 120 / 1000 = 599808 kHz
  - compatible = "oneplus,waffle-aa545-p3-panel"
- 他们的 DT 带 `simple-framebuffer`（0xd5100000，bootloader FB）和 `ramoops`
- `build/init`：挂 LABEL=linuxroot + switch_root，失败回退 USB telnet shell
- 重要提醒：**MDSS 在面板驱动加载前保持关闭**，先用 bootloader framebuffer

## 我们的落地方式
- 用 `linux-git` 的 git worktree 直接 checkout `v7.3-rc7`（已 fetch tag，不用重新 clone）
  - 路径：`/home/joseph/mainline-waffle/kernel-rc7`
  - 已 `git am 0001-0004` + `git apply 0005-0006`，全部干净应用
- `waffle_defconfig` 已拷入，并把 `DRM_PANEL_ONEPLUS_WAFFLE`、`PHY_QCOM_QMP_COMBO` 改为内置
- 正在后台编译（`make O=out ARCH=arm64 LLVM=1 -j8 Image dtbs`）
- 编译产物预期：
  - `kernel-rc7/out/arch/arm64/boot/Image`
  - `kernel-rc7/out/arch/arm64/boot/dts/qcom/sm8650-oneplus-waffle.dtb`

## 明天第一步
1. 确认 rc7 编译产物存在
2. 用他们的 Image + DTB 生成 ESP（`make-esp.sh`），刷入 recovery_a，UEFI 启动
3. 串口看 msm/DSI/panel probe；预期屏幕点亮（他们已验证）
4. 如果显示正常，再决定是否迁回我们的 7.3.8 树，或直接基于 rc7 继续

## 关键教训（补充）
- `kexec -l --dtb=FILE` 在这套 kexec-tools 上不生效，实际沿用 live DTB；
  要换 DTB 必须走一次 UEFI 启动
- 长任务不要用 `| tail`（会缓冲到结束），应写日志文件
- 不要给串口 shell 反复发 EOF（会形成“新 shell 立刻 EOF 退出”的死循环）；
  后面应改成网络命令通道（HTTP 拉 cmd.sh + nc 回传输出）

---

# 2026-12-09 白天：切到社区 rc7 方案 + 网络命令通道

## ccache 的坑
`build-env.sh` 里虽然导出了 `CC="ccache clang"`，但 `make ... LLVM=1` 会把 CC 覆盖成 clang，
ccache 实际没被使用。修复：命令行显式传
`make ... LLVM=1 CC="ccache clang" HOSTCC="ccache clang"`
已写入 `build.sh`。验证方式：`ccache -s` 里 Cacheable calls 增长。

## rc7 方案编译成功
- worktree：`kernel-rc7`（v7.3-rc7，由 `linux-git` worktree 生成，避免重新 clone）
- 补丁：`git am 0001..0004` + `git apply 0005..0006`，全部干净应用
- defconfig：`waffle_defconfig`，并把 `DRM_PANEL_ONEPLUS_WAFFLE`、`PHY_QCOM_QMP_COMBO` 改为 =y
- 产物：`kernel-rc7/out/arch/arm64/boot/Image`（53M）、
  `.../dts/qcom/sm8650-oneplus-waffle.dtb`（181K）
- 内核到 init：**15.6s**（rc7 比我们 7.3.8 的树快很多）

## 网络命令通道（替代脆弱的串口）
- `initramfs/init`（v12）新增轮询：
  每 2 秒 `wget http://10.0.0.1:8000/seq`，变化则拉 `cmd.sh` 执行，
  输出 `nc -w 2 10.0.0.1 9999` 回传
- 主机侧：`./netcmd.sh '命令'`，配合 `tcp-recv.py` 接收输出（host 没有 nc）
- HTTP 服务：`python3 -m http.server 8000 --bind 0.0.0.0`（`/tmp/opencode/http`）
- 注意：`pkill -f 'http.server 8000'` 会匹配到自己的命令行，改用 `http[.]server`

## 启动镜像
- `esp-recovery23.img`：rc7 Image + rc7 DTB + initramfs v12（含网络命令通道）
- 启动方式同前：写 `recovery_a`，`fastboot boot` Mu-Silicone UEFI

---

# 🎉 显示打通（2026-12-09 07:20）

## 结果
- **OnePlus 12 mainline 显示工作：1440x3168，msm DRM + DSI + DSC 命令模式面板**
- 屏幕显示 fbcon console 文字
- 生效配置：`kernel-rc7`（v7.3-rc7 + 社区 0001-0006 补丁）+
  `waffle_defconfig`（`DRM_PANEL_ONEPLUS_WAFFLE=y`、`PHY_QCOM_QMP_COMBO=y`）

## 验证到的状态
```
msm_dpu ae01000.display-controller: bound ae94000.dsi (ops dsi_ops)
[drm] Initialized msm 1.13.0 for ae01000.display-controller on minor 1
[drm] fb0: msmdrmfb frame buffer device
/sys/class/drm: card1, card1-DSI-1 = connected/enabled, modes = 1440x3168
/sys/class/graphics/fb0: 1440,3168, 32bpp, stride 5760
背光: /sys/class/backlight/ae94000.dsi.0 (max 3332)
时钟: disp_cc_mdss_mdp_clk_src 514MHz, pclk0 194.3MHz, byte0 182.2MHz
```

## 关键坑：首次 enable 拿不到 ctl_start 中断
```
dpu_encoder_helper_wait_for_irq: encoder is disabled,
  callback=dpu_encoder_phys_cmd_ctl_start_irq, IRQ=[1, 9]
```
命令模式首次 enable 会漏掉 ctl_start（TE/kickoff），屏幕保持黑。
**解决：blank/unblank 一次**（`echo 1 > fb0/blank; sleep 1; echo 0 > fb0/blank`），
重新走 disable/enable 后正常点亮。
已自动化到 initramfs v13，并顺带把背光拉满：
- 等 `/dev/fb0` 出现 → sleep 2 → blank 1 → sleep 1 → blank 0 → 背光设 max
- 日志标记 `waffle: display kicked`

## 当前可用的完整链路
```
UEFI (Mu-Silicium) → ESP23 → systemd-boot(devicetree waffle.dtb)
  → rc7 Image + initramfs v13 → msm DRM + panel AA545 → fbcon on screen
  → USB ACM + USB NCM + 网络命令通道 (netcmd.sh)
```

## 网络命令通道（已实战验证）
- 手机 init 轮询 `http://10.0.0.1:8000/seq` → 拉 `cmd.sh` 执行 → `nc` 回传
- 主机：`./netcmd.sh '命令'`
- 用途：kexec 新内核、读 dmesg、改背光、验证显示，全程不碰串口
- 已验证可用它从运行中的系统 kexec 到新 initramfs

## 下一步候选
1. rootfs / 图形界面（参考仓库有 Arch + Smithay compositor 方案，可借鉴）
2. 触摸（S3910，0004 补丁已打好，需确认 SPI/驱动）
3. WiFi（WCN7850/ath12k，需要固件/板级数据）
4. 自动点亮已在 init 中，可再观察是否每次都能成功

---

# 2026-12-09 上午：显示/触摸/Alpine 桌面全部打通

## 已完成（重要里程碑）
1. **显示**：rc7 + 社区补丁，AA545 面板 1440x3168，msm DRM + DSI + DSC
   - 首次 enable 漏 ctl_start 中断 → init 里 blank/unblank + 背光拉满自动修复
   - `waffle: display kicked` 标记
2. **触摸**：Synaptics S3910 / TouchComm v1 驱动，`event2` 有事件
   - 注意：**kexec 启动后 SPI 会超时**（geni SPI 状态问题），UEFI 启动正常
3. **Alpine 3.25 rootfs（RAM）**：下载 tar → tmpfs → switch_root
   - 网络：USB NCM + NAT（笔记本 wlp2s0 masquerade）+ DNS 1.1.1.1
   - 软件源：清华 TUNA / USTC（https 需要 ca-certificates；http 部分镜像 403）
   - 装了 weston/mesa/udev/seatd，**Weston 桌面 + libinput 触摸**跑通
4. **网络命令通道**：手机轮询 `http://10.0.0.1:8000/seq` + `cmd.sh`，输出 `nc` 回传
   - 主机 `./netcmd.sh '命令'`，不用串口
5. **f2fs 持久化分区已建**：`vm-bootsys_a`（/dev/sde21，537MB，A 槽闲置）
   - mkfs.f2fs + 复制完整 rootfs（含 weston 等，340MB）
   - 可以挂载、可以 chroot 跑 init（不崩）

## 未解决
- **switch_root 到 f2fs 根会崩/挂**（panic=0 停住，USB 不枚举，日志拿不到）
  - 排除：f2fs 挂载本身正常、压缩参数无害（Image 没开 compression 特性）、rootfs 内容正常（chroot 验证）
  - 待查：switch_root 之后（rootfs init 的 devtmpfs/setsid/display kick？）或 f2fs 负载
- 串口早期日志抓不到：ttyGS0 要等 gadget；earlycon 只在 UEFI 下可用（efifb）

## 分区备忘（sde，LUN4，4K 逻辑块）
- recovery_a = sde28（100M，当前 ESP/FAT32）
- recovery_b = sde62（100M，空闲）
- vm-bootsys_a = sde21（537M，f2fs 持久化 rootfs）
- boot_a = sde13（192M）、vendor_boot_a = sde24（192M）等 A 槽全空闲
- userdata 在 sda（1TB f2fs，未动）

## 明天计划
1. **UEFI 刷进 recovery_b**：`fastboot flash recovery_b Mu-waffle-0.img`，
   以后 `reboot recovery` 直接进 UEFI（先备份 recovery_b）
   - 若 ABL 固定读 recovery_a，则改为 UEFI→recovery_a、ESP→boot_a（192M）
2. **RAM Alpine + /persist**：rootfs 用内存版（稳定），f2fs 挂 `/persist` 存数据
3. 单独调试 switch_root 到 f2fs 的崩溃（需要可靠日志手段）
4. 主线下加 `reboot bootloader` 小工具（RESTART2），彻底脱离 Android

## 工具
- `netcmd.sh`（HTTP 命令通道）、`tcp-recv.py`
- `make-esp.sh`、`kexec-loop.sh`、`ttycmd.sh`
- `esp-recovery27.img`（rc7 + initramfs v16 + rc7 DTB）

---

# 2026-12-09 晚：持久化 rootfs 尝试与结论

## 已确认可用（保持）
- rc7 内核 + ESP + UEFI 启动
- 显示 1440x3168（earlycon=efifb + msm + DSC）
- 触摸 S3910
- RAM Alpine rootfs（tmpfs）+ Weston + udev/seatd，桌面和触摸验证通过
- 网络命令通道 netcmd.sh、kexec 迭代

## 持久化尝试（未稳定）
目标：f2fs 分区 `/dev/sde21`（vm-bootsys_a，537MB）作为根，直接启动、不再解压。

已做：
- mkfs.f2fs + 复制完整 rootfs（含 weston 等）
- initramfs 等 `/dev/sde21` 出现后挂载、switch_root（曾成功进入 f2fs 根）
- 标准 initWith busybox init + inittab：
  - `::sysinit:/bin/sh /etc/waffle.start`
  - `ttyGS0::respawn:/bin/sh -i`
- waffle.start 负责 proc/sys/dev、USB gadget、网络、显示点亮、poller

发现的问题：
1. **复制 rootfs 时用了 `--exclude=proc --exclude=sys`，把目录本身也排除了**
   → f2fs 根没有 /proc、/sys
   → 启动后 mount proc/sys 失败、configfs 不可用、gadget 建不起来
2. **console=ttyGS0 + ttyGS0 上的 shell 会互相灌数据**
   → tty 缓冲区塞满、写操作阻塞、最终疑似内核卡死，被 watchdog 复位
   （表现为手机 1–2 分钟后自己重启）
3. switch_root/标准 init 组合下，PID1/gettys 的行为还需要更严谨的配置

## 下一步（干净方案）
1. 在**主机上离线生成**完整的 f2fs rootfs 镜像（包含空的 /proc /sys /dev /tmp /run 挂载点），
   而不是从运行中的系统 tar 复制
2. 启动项直接 `root=/dev/sde21 rootfstype=f2fs rootwait rw init=/sbin/init`
   （无 initramfs、无 switch_root）
3. **内核 console 只保留 tty0**；ttyGS0 只给 shell（不作为 console）
4. 用 netcmd（网络）做控制通道；串口仅兜底
5. 在 chroot 里先验证 /sbin/init + inittab + waffle.start 的完整启动流程

## 当前镜像
- `esp-recovery32.img`：无 initrd、直接挂 f2fs 根（待 f2fs 根补全目录后可用）
- `esp-recovery31.img`：v19 initramfs + switch_root /sbin/init
- `esp-recovery28.img`：waffledebug（debug initramfs）
