# 2026-12-09 深夜：UEFI 崩溃根因 + 持久 rootfs 稳定 + telnetd

## 1. UEFI `ArmCpuDxe` 断言：根因是 fdt-merge 越界读配置表

现象：`fastboot boot Mu-waffle-0.img` 之后偶发/频繁在屏幕上出现
`ASSERT [ArmCpuDxe] CpuExceptionHandlerLib.c(438)`，手机停在 UEFI，USB 不枚举。

抓取：从 Android 直接 `dd` 出 `recovery_a`（FAT32 ESP），主机挂载后读根目录的
`log.txt`（Mu 的 LogToFileDxe 写出）。关键片段：

```
ConvertPages: failed to find range 140000000 - 14000AFFF
Loading driver at 0x000CD87D000 EntryPoint=0x000CD87E000   (名字为空)
Synchronous Exception at 0x00000000CD880078
ESR 0x96000004  FAR 0x1452DB7BDFE2C068
Data abort: Translation fault, zeroth level
```

`ESP/EFI/BOOT/BOOTAA64.EFI` 是 **fdt-merge**（来自 Ace5 项目的预编译二进制，
sha256 `48227934…`，本机没有源码）。它的 PE `ImageBase = 0x140000000`，
`SizeOfImage = 0xb000`，正好对应 `ConvertPages` 失败的那段。

反汇编崩溃点（RVA 0x3078）是 libfdt 的 `fdt_check_header`：

```
140003068: tst  x0, #7
140003078: ldr  w8, [x0]        ← 崩在这，x0=0x1452DB…
140003080: movk w9, #0xd00d     ; magic 0xd00dfeed
```

调用者（RVA 0x1790）：

```
140001770: madd x24, x20, #0x18, x9   ; 遍历 24 字节元素的数组
140001780: ldr  x27, [x24, #0x10]     ; 取 +0x10 当 FDT 指针
14000178c: bl   0x140003068           ; 拿去 fdt_check_header
```

`0x18` 元素、`+0x10` 是指针 = **EFI 配置表** `{GUID, VendorTable}`。fdt-merge
在固件配置表里找 FDT，**不先比对 GUID，直接对每个 VendorTable 调
`fdt_check_header`，并且索引越界一格**。越界那格的内容每次启动不同：是正常
堆指针时只是校验失败、继续；是 canary 类垃圾（如 `0x1452DB…`）时就
`ldr` 未映射地址 → data abort → ArmCpuDxe 断言。

**为什么 waffle 上必现"越界"**：我们的 `waffle.fdf` 里 Device Tree 那段是注释掉的，
也没有 giulia/Ace5 的 `FdtDxe` 补丁，所以固件**根本没有安装 FDT 配置表**。
fdt-merge 永远走"没找到"分支，扫完整张表再读一格 → 概率崩。

### 修复（已采用）
绕过 fdt-merge，让 `EFI/BOOT/BOOTAA64.EFI` 直接等于
`EFI/systemd/systemd-bootaa64.efi`。`loader/entries/arch.conf` 本来就有
`devicetree /waffle.dtb`，所以内核照常拿到 mainline DTB；`/memory` 的占位
（size=0）由内核 EFI stub 用 EFI memory map 填充；`hyp@80000000` 等
reserved-memory 在 `waffle.dtb` 里已有真实 reg。

代价：丢掉 fdt-merge 想合并的 **Gunyah RM capids**（每启动一次由 ABL 注入），
当前显示/触摸/USB/rootfs 用不到。以后要上 Gunyah（看门狗/电源域）时的正解：
1. 把 `ace5-patches/uefi-patch/mu-silicium-fdt-hob.patch` 的 `FdtDxe` 移植到 waffle；
2. 修 fdt-merge：先比对 `gFdtTableGuid`，找不到就立刻停，不越界。

镜像：`esp-recovery33.img`（BOOTAA64 = systemd-boot，无 fdt-merge）。

## 2. 持久 rootfs 稳定；"跑一会儿复位"的元凶是手搓 poller

绕过 fdt-merge 后 UEFI → systemd-boot → rc7 内核 → f2fs 根正常，USB gadget 在
启动后约 58s 枚举。但当时 f2fs 里是"gadget + HTTP poller"版 `waffle.start`，
启动后 1–2 分钟复位回 Android。

对照实验（`waffle.start` 每秒把 uptime + dmesg 同步落盘到 f2fs）：

| 版本 | 结果 |
|---|---|
| minimal（只挂 proc/sys/dev） | >60s 存活 |
| gadget + net（无 poller） | >147s 存活，`hb2` 连续 |
| gadget + 手搓 poller | ~60s 内复位回 Android |
| gadget + net + telnetd | 稳定，uptime 连续增长 |

结论：复位是**手搓 HTTP poller（每 2s wget + nc 回传）触发的**，不是 rootfs/内核本身。
已彻底移除 poller。

附带发现：NCM 上**大块 TCP 传输会卡在约 60KB**（busybox nc 报 `punt!`），
ICMP 和小命令正常。这是个独立的 dwc3/NCM 问题，后面值得查；当前 telnet 的小命令
不受影响。

## 3. 控制通道改为标准 telnetd

- Alpine 的 `busybox` 不带 `telnetd`，安装 `busybox-extras`（1.38.0-r9）：
  - `/bin/busybox-extras`（aarch64，动态链接 musl）
  - `/usr/sbin/telnetd -> /bin/busybox-extras`
- `waffle.start` 末尾：`/bin/busybox-extras telnetd -l /bin/sh -p 23 &`
- 主机：`socat - TCP:10.0.0.2:23`（脚本单条命令）或 `busybox telnet 10.0.0.2`（交互）
- 注意 busybox telnet 在管道里会进 character mode，不适合脚本化；脚本用 socat。
- 串口辅助：`serial_sh.py` 会先 `exec /bin/sh` 换成非交互 shell，避免 ash 行编辑
  注入 `ESC[6n` 把长命令拆坏。

## 4. 显示自愈已固化进 rootfs

rootfs 版 `waffle.start` 现在会等 `/dev/fb0` 出现，做一次
`blank=1 → sleep 1 → blank=0`，并把背光设为 `max_brightness`。实测：
`fb0/blank=0`、背光 `3332/3332`、DSI `connected`，屏幕点亮。

## 5. 当前持久 rootfs 状态

- 根：`/dev/sde21`（f2fs，vm-bootsys_a），`root=/dev/sde21 rootfstype=f2fs
  rootwait rw init=/sbin/init console=tty0`
- init：busybox init + `/etc/inittab`
  - `::sysinit:/bin/sh /etc/waffle.start`
  - `ttyGS0::respawn:/bin/sh -i`（串口兜底）
- `/etc/waffle.start`：mount + 显示自愈 + gadget(NCM/ACM) + 10.0.0.2/24 + telnetd
  + 5s 心跳/最后 dmesg（md5 `61863824c046cd2c42974e504c58f712`，3324 字节）
- 主机 NCM：`enp0s20f0u2i2`，MAC `6a:1e:2b:3c:4d:5e`，`10.0.0.1/24`

## 6. 尚未做 / 下一步

1. **独立启动（不依赖主机）**：目前仍靠 `fastboot boot Mu-waffle-0.img`。
   两条路：
   - 把 Mu 引导镜像刷到 `boot_a` 并 `set-active=a`（UEFI 从闪存启动，ESP 仍在
     `recovery_a`）；
   - 或用已构建好的 `abl/{boot,init_boot,vendor_boot,dtbo}.img` 走参考仓库的
     ABL GKI 链（slot A，`vbmeta_a` 关校验）。ABL 路线最独立，且触摸在 ABL 下
     比 kexec 更稳。
2. 桌面：在持久 rootfs 上起 Weston/seatd/udev，验证触摸（event0–3 存在）。
3. NCM 60KB TCP 卡死 / 之前的 poller 复位，若还想要网络命令/文件传输需进一步查。
4. 把 `ttyGS0::respawn` 换成非交互 shell，或改用 getty，减少串口行编辑问题。

## 关键文件

- `esp-recovery33.img`：绕过 fdt-merge 的 ESP（当前在用）
- `esp-recovery32.img`：旧版（fdt-merge + 直接 f2fs 根）
- `abl/` + `build-abl-images.sh`：ABL GKI 镜像（备选独立启动路线，未刷）
- `ace5-patches/uefi-patch/mu-silicium-fdt-hob.patch`：FdtDxe 补丁（未来 Gunyah）
- `tn.py` / `serial_sh.py`：主机侧 telnet / 串口命令工具
- `/tmp/opencode/bbextras/`：`busybox-extras` 解包内容

## 7. 独立启动（已完成，2026-12-09 21:00）

不再依赖主机 `fastboot boot`：把已验证的 UEFI 引导镜像直接刷进 `boot_a`，
切 A 槽。启动链变为：

```
PBL → XBL → ABL → boot_a (Mu-Silicium UEFI + BootShim)
  → ESP /dev/sde28 (recovery_a) → systemd-boot → devicetree /waffle.dtb
  → rc7 内核 → root=/dev/sde21 f2fs → /sbin/init → waffle.start
```

刷写命令（`vbmeta_a` 先 `dd` 出来，当前 Flags=3 已禁用校验）：

```
fastboot flash boot_a uefi-waffle/.work/uefi/Mu-waffle-0.img
fastboot --disable-verity --disable-verification flash vbmeta_a vbmeta_a.img
fastboot --set-active=a
```

验证：
- 首次独立启动：UEFI 启动后 `ttyACM after 61s`，gadget 正常；
- 系统内 `reboot -f` 后：`ttyACM gone after 1s` → `ttyACM back after 58s`，
  自动回到 Linux；
- 屏幕 self-kick 正常（`FB=0`）。

**注意 ABL 的 7 次重试限制**：Linux 不会像 Android 那样
`mark-boot-successful`，每次启动可能消耗一次重试；耗尽后 ABL 回落 B 槽
（Android）。目前用 `fastboot --set-active=a` 可重置。后续若要真正无限
独立启动，需要从 Linux 写 `misc` 的 slot metadata（或者在 ABL 侧处理）。

**恢复 Android**：`fastboot --set-active=b`（Vol-Down + Power 进 fastboot）。

`boot_a` 原镜像备份：`boot_a-full.img`（201MB）。

## 8. 桌面与触摸验证（2026-12-09 晚）

持久 rootfs 上的图形栈（Alpine 包）：
`weston`、`weston-backend-drm`、`libweston`、`mesa`、`libinput`、
`libinput-udev`、`eudev`、`seatd`。

启动方式（telnet 进 rootfs 后）：

```sh
/sbin/udevd --daemon
udevadm trigger; udevadm settle
setsid seatd -g video >/var/log/seatd.log 2>&1 &      # 或 nohup
mkdir -p /run/user/0 && chmod 700 /run/user/0
XDG_RUNTIME_DIR=/run/user/0 LIBSEAT_BACKEND=seatd SEATD_SOCK=/run/seatd.sock \
  weston --backend=drm --idle-time=0 --log=/var/log/weston.log &
```

结果：
- `Output DSI-1 (crtc 103) 1440x3168@120.0, preferred/current, 599.8 MHz`
- 输入设备被识别并关联到 DSI-1：`event2 - Synaptics TouchComm Touchscreen`、
  `event0 pmic_pwrkey`、`event1 pmic_resin`、`event3 gpio-keys`
- weston PID 502，desktop-shell / weston-keyboard 正常
- **触摸实测可用**（`weston-simple-touch` 跟随手指画点；用户确认"有反映"）

坑：
- Weston 16 **不再接受 `--tty=1`**（`fatal: unhandled option: --tty=1`），去掉即可；
  DRM 后端通过 seatd 拿到 seat/VT。
- Wayland socket 这次是 **`wayland-1`**（不是 `wayland-0`），客户端要设对
  `WAYLAND_DISPLAY`。
- busybox `setsid` 在进程已是组长时不真正脱离会话，telnet 一断就 SIGHUP；
  常驻进程用 `nohup ... &` 更可靠。
- `weston-terminal` 这个包没装；`weston-eventdemo` 的日志会被后启动的
  `simple-touch` 顶层窗口挡住（触摸事件只发给最上层 surface）。

尚未固化：Weston/seatd/udev 目前是手动从 telnet 起的，还没写进
`/etc/waffle.start`（下一步可做成开机自启）。

## 9. 解除 ABL 的 7 次重试限制（qbootctl）

### 机制
Qualcomm ABL 的 A/B "启动成功/剩余重试"**不在 `misc`**，而存在 **GPT 分区表里
`boot_<slot>` 分区的属性位**（bits 48–63，其中 bit 54 是 successful；重试计数
也在这段 vendor 位里）。`misc` 里 AOSP 的 `bootloader_control`（偏移 0x800）
在这台机器上是全 0，说明 Oppo ABL 用的是 GPT 属性这套。

实测（从 Linux 内部连续 `reboot`）：

```
boot 1..5   linux back 57–59s
boot 6      ANDROID back 18s   ← 触底回落
```

回落时 fastboot 读到的状态：

```
current-slot: b
slot-unbootable:a: yes   slot-successful:a: no   slot-retry-count:a: 0
```

`fastboot --set-active=a` 会清掉 unbootable 并把重试重置：

```
current-slot: a
slot-unbootable:a: no    slot-successful:a: no   slot-retry-count:a: 7
```

### 解法
用标准工具 **`qbootctl`**（Alpine community `qbootctl-0.2.2-r1`）：

```sh
qbootctl            # dump: Active/Successful/Bootable
qbootctl -m a       # 把槽 A 标记 successful
```

成功的表现：

```
SLOT _a: Marked boot successful
SLOT _a:  Active 1  Successful 1  Bootable 1
SLOT _b:  Active 0  Successful 1  Bootable 1
```

`successful=1` 之后，ABL 不再对每次启动扣 `tries_remaining`。

### 坑
- `qbootctl` 通过 **`/dev/disk/by-partlabel/`** 找 `boot_a`/`boot_b`；这个目录是
  **udev** 建的。如果 `waffle.start` 在 udevd 之前跑 qbootctl，会报
  `Failed to open bootdev dir`。所以脚本里必须先：
  ```sh
  /sbin/udevd --daemon
  udevadm trigger; udevadm settle
  ```
- 我们的内核 cmdline 没有 `androidboot.slot_suffix`，qbootctl 会打印
  `Couldn't find cmdline arg: 'slot_suffix'` 但仍能工作；保险起见显式传槽名
  `qbootctl -m a`。

### 已固化
`/etc/waffle.start` 现在顺序为：mount → **udevd + udevadm settle** →
**`qbootctl -m a`** → 显示自愈 → gadget/net → telnetd。
（md5 `48b8681ec6c130c5331be6ef29887ead`）

### 验证
连续重启 **8 次**（超过 7 次阈值），**8/8 全部回到 Linux**（每次 58–59s），
没有一次回落 Android：

```
boot 1..8: linux back 58–59s
```

对照：加 `qbootctl` 之前，同一台机器在第 8 次启动（循环 boot 6）回落 Android。
现在 `qbootctl` dump 为：
```
Current slot: _a
SLOT _a:  Active 1  Successful 1  Bootable 1
SLOT _b:  Active 0  Successful 1  Bootable 1
```

**结论：7 次重试限制已解除，持久 rootfs 可无限独立启动。**

## 10. Android 恢复 + 当前最终状态（2026-12-09 深夜）

### 事故
为了给 Phosh 腾空间，误把 `super` 里 `product_a` 的**主 extent**
（物理扇区 3,243,008，2,423.5 MiB）当空闲格式化。LP 元数据显示
`product_a` 与 `product_b` 的 extent **完全重叠**——这是 virtual A/B 的
**共享基础镜像**，不是"仅 A 槽闲置"。结果 Android B 的 `/product` 被破坏，
B 启动失败并回落 Linux。

### 恢复（官方 sideload）
- 下载 `lineage-24.0-20261203-nightly-waffle-signed.zip`（1.91GB，南大镜像）
  和 `recovery.img`（100MB，sha256 `4833f981…`，与 `recovery_b-backup.img` 相同）。
- `fastboot boot recovery.img` → **`Bad Buffer Size`**（bootloader 内存缓冲区
  装不下 100MB）。
- `fastboot flash recovery_a recovery.img` + `reboot recovery` → **没起来**
  （A 槽 `vendor_boot_a` 非原厂，recovery 内核缺 DTB，最后掉回 fastboot）。
- 改为 `fastboot --set-active=b` + `fastboot reboot recovery`，用 B 槽原厂
  `recovery_b`/`vendor_boot_b` 成功进入 recovery。
- `adb sideload lineage-…zip`：OTA 装到 **inactive 槽 = A**，同时修正 A/B
  共享的 product 基础镜像；安装后自动重启，**Android 正常启动（slot A）**。

### 现在各槽
- **A 槽 = Android 最新 LineageOS 20261203**：`current-slot=a`，`/product` 恢复，
  `adb` 正常。`boot_a`/`recovery_a`/`vendor_boot_a` 已被 OTA 写成 Android 镜像。
- **B 槽 = 旧 Android**（boot_b/vbmeta_b 仍旧；共享 product 已被 OTA 修正，未验证）。
- **Linux rootfs（vm-bootsys_a，f2fs，/dev/sde21）完好**，但 `boot_a` 的 UEFI 和
  `recovery_a` 的 ESP 都被 Android 覆盖，**当前不能直接启动 Linux**。
- Phosh 的 `/usr`（曾建在 product 主 extent 的 ext4）已被 Android product 覆盖，
  **Phosh 安装丢失**。

### 恢复 Linux（下次）
1. `fastboot flash boot_a uefi-waffle/.work/uefi/Mu-waffle-0.img`
2. `fastboot flash recovery_a esp-recovery33.img`（ESP）
3. 必要时 `fastboot --disable-verity --disable-verification flash vbmeta_a vbmeta_a.img`
4. `fastboot --set-active=a` → 启动 Linux（rootfs 仍在 vm-bootsys_a）
5. Linux 空间改用**缩 userdata**：从 userdata 尾部缩 ~4GB 建独立 Linux 分区
   （**不要再碰 super 的逻辑分区**，A/B 共享）。
6. 重装 Phosh，并补 **Adreno `gen70900_sqe.fw`**（从手机 vendor/固件分区提取，
   或从 `linux-firmware-qcom` 取对应文件），否则 phoc EGL 初始化失败。

### 关键文件
- `dl/lineage-waffle.zip`（1.91GB，sha256 `84954b10…`）
- `dl/recovery.img`（100MB，sha256 `4833f981…`）
- `/tmp/opencode/rebootarg`（aarch64 静态，`reboot(RESTART2,"bootloader")`；
  用 Android prebuilt clang + `-nostdlib` 编译）
- `esp-recovery33.img`、`uefi-waffle/.work/uefi/Mu-waffle-0.img`

### 教训
- **不要**把 `super` 里 A/B 任一逻辑分区当"闲置空间"：virtual A/B 的 base 是共享的，
  `*-cow` 才是各自的差异层。
- 给 Linux 腾空间：从 **userdata** 缩（f2fs online shrink + GPT），或外接存储；
  不要再碰 `super`。
