# 一加 12（waffle / PJD110）Mainline 移植：硬件清单与差距分析

日期：2026-12-06
目标：把 mainline Linux（以 `DianKuang0120/Mainline-Kernel-For-OnePlus-Ace5`，Linux 7.2.11 为参考）
移植到一加 12。

## 0. 数据来源

| 数据 | 来源 | 说明 |
|---|---|---|
| 设备树叠加层 | `kbak/dtbo_b.img` | 24 个 waffle DTB overlay，手机 `ro.boot.dtbo_idx=10`，分析使用 `e10` |
| 基础 SoC DTB | `kbak/vendor_boot_b.img` 内 `dtb` | 6 个 DTB（Cliffs / Pineapple / PineappleP 等），提取 Pineapple 基础 DTB |
| 内核模块清单 | `vendor_boot` 的 vendor ramdisk | 374 个 `.ko`，用于确认外设驱动/芯片 |
| 对比对象 | Ace 5 mainline 的 `sm8650-oneplus-giulia.dts` | 同 SM8650，作为设备树模板 |
| 设备属性 | `adb shell getprop` | `PJD110 / OP5929L1`、`prjname=22825`、`sku=23`、`dtbo_idx=10` |

产物目录：

```
hardware/pineapple-base.dts        # SM8650 基础 DTB（反编译）
hardware/waffle-dtbo-e10.dts       # 本机实际使用的设备树 overlay（dtbo_idx=10）
hardware/waffle-dtbo-e10.dtb       # 原始 overlay
hardware/giulia-mainline.dts       # Ace 5 mainline 设备树（对照）
hardware/vendor-ramdisk-modules.txt# 374 个厂商内核模块清单
```

## 1. 硬件清单（waffle）

| 子系统 | 硬件 | 证据 | 备注 |
|---|---|---|---|
| SoC | Qualcomm SM8650（pineapple） | base DTB、`ro.boot.product.vendor.sku=pineapple` | 与 Ace 5 同 SoC |
| 平台 | Pineapple MTP,waffle；project 22825，SKU 23 | DTB model、`ro.boot.prjname` | dtbo_idx=10 |
| PMIC | pm8550 / pm8550b / pm8550ve / pm8550vs / pm8010 / pmk8550 / pmr735d | overlay | 与 giulia 同一套 |
| 屏幕 | `AA545`，P1 A0006 / P3 A0005，1440×3168，DSC cmd mode，LTPO 120Hz | overlay 面板节点 + touch display-coords | 需要写 mainline panel 驱动 |
| 触控 | Goodix GT9916S（SPI）；Synaptics S3910 为 disabled 备选 | `qcom,touch-active="goodix,gt9916S"` | 两个面板供应版本 |
| 指纹 | 屏下光学，`fingerprint_dev`（uff,gpio_irq/reset） | overlay + `oplus_bsp_uff_fp_driver.ko` | TrustZone TA，mainline 最难 |
| 音频 | WCD939x codec；WSA884x 内置功放；NXP TFA98xx ×2（I2C 0x34/0x35） | overlay + `nxp,tfa98xx` | 与 giulia 的功放方案不同 |
| 振动 | AW8697（`aw8697.ko`）+ qcom hv-haptics + si_haptic | vendor ramdisk + overlay | giulia 只用 hv-haptics |
| 充电 | OPLUS 充电框架（common/PPS/UFCS/PLC/smart charge），HL7227 电荷泵，P9415 无线充 RX | overlay + 模块清单 | 100W SuperVOOC，mainline 无现成驱动 |
| NFC | NXP NQ（`nq@28`），`oplus_nfc.ko` | overlay + 模块清单 | giulia 用 nxp-nci，主线上有驱动 |
| WiFi/BT | `qcom,cnss-kiwi`（WCN7850） | overlay | mainline `ath12k` 支持 WCN7850 |
| 基带 | SM8650 内置 X75，IPA/QRTR | base DTB + giulia 已验证 | 参考 giulia 的 IPA/QRTR 配置 |
| USB | DWC3 + PM8550B eUSB2 repeater | overlay | mainline 有驱动 |
| 存储 | UFS 4.0（SM8650 UFSHC） | base DTB | mainline 有驱动 |
| 传感器 | SSC/FastRPC（加速度、陀螺、磁力、接近、光线）；霍尔 MXM1120（三段式按键） | overlay + 模块清单 | 依赖 libssc / 厂商算法 |
| 相机 | 4 路 `cam-sensor0..3` + eeprom/actuator/ois；公开规格：LYT-808 主摄、OV64B 潜望、IMX581 超广角、IMX615 前摄（待 DTS 最终确认） | overlay + 公开资料 | mainline ISP/3A 是最大难点 |

## 2. 与 Ace 5（giulia）的差异

### 可以直接复用
- `sm8650.dtsi` SoC 级节点（CPU/GPU/显示控制器/UFS/USB/PCIe/PCIe WiFi/remoteproc）
- PMIC 组合与 regulator 框架
- 基带/IPA/QRTR、Gunyah、FastRPC 相关配置
- WiFi/BT（WCN7850）方案
- NFC（NXP NCI）大体同族

### 需要重做/适配
| 项目 | giulia（Ace 5） | waffle（一加 12） | 工作量 |
|---|---|---|---|
| 面板 | 1.5K，off-tree panel 驱动 | `AA545` 1440×3168，DSC/120Hz | 大：写 panel 驱动 + 初始化序列 |
| 触控 | 主线/off-tree（需确认） | Goodix GT9916S | 中：SPI + GPIO + 中断，驱动可参考 Goodix 主线驱动 |
| 指纹 | `goodix,gf3626`（off-tree/TA） | `fingerprint_dev`（UFF） | 大：TA/QSEECom，大概率无法完美 |
| 音频功放 | 与 waffle 不同 | TFA98xx ×2 + WSA884x | 中：TFA98xx 有主线驱动，需适配 I2C/GPIO |
| 振动 | qcom hv-haptics | AW8697 | 中：AW8697 有 out-of-tree/主线候选 |
| 充电 | OPLUS 充电 | OPLUS 100W + 电荷泵/无线充 | 大：厂商框架，需自己写/裁剪 |
| 相机 | IMX355/IMX906 等 | LYT-808/OV64B/IMX581/IMX615 | 很大：4 个 sensor + ISP + 3A |
| 三段式按键 | 有 | MXM1120 霍尔 | 小：GPIO/IIO 输入设备 |

### 参考：giulia 自己的完成度
其 README 状态：指纹 ❌、相机 ⚠️、通话音频 ⚠️、GPS 精度 ⚠️。
也就是说，即使移植成功，waffle 也应以“日常可用”为目标，而不是 100% 完美。

## 3. 建议的 bring-up 顺序

1. **构建验证**：先按 giulia 的 defconfig/DTS 在本地编译 mainline，确认工具链和打包流程。
2. **waffle 最小 DTS**：复制 giulia DTS，改 model/compatible，保留 SoC/PMIC/UFS/USB，关闭显示/触控/相机/充电等未适配节点。
3. **第一次启动**：`fastboot boot` 一个带 initramfs 的 boot.img，目标进入 initramfs + USB 网络（RNDIS/CDC），不改任何分区。
4. **显示 + 触控**：移植 AA545 panel 驱动，接 GT9916S，先点亮 + 触摸。
5. **存储/USB/充电**：确认 UFS、USB host/device、PD。
6. **无线/音频/传感器**：WiFi/BT、TFA98xx、SSC 传感器、霍尔。
7. **基带/通话**：参考 giulia 的 IPA/QRTR + AGM。
8. **相机/指纹**：最后处理，预期最难。

## 4. 风险
- 没有原理图，GPIO/regulator 只能从下游 DTS 和 overlay 反推。
- 面板/触控/充电/相机等外设驱动需要自己写或移植，工作量远大于 SoC bring-up。
- 指纹依赖高通 TA，mainline 缺少 QSEEComCompat 容器，可能长期不可用。
- 建议始终只用 `fastboot boot` 实验，保留 `boot_b` / `init_boot_b` 备份。
