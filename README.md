# Skyward Recovery 助手 (`skyward_helper`)

> ⚠️ **高风险分区刷写警告 / HIGH-RISK PARTITION FLASHING WARNING**
>
> 本模块包含对 Android 底层关键分区（`vendor_boot` / `recovery`）进行直接读取、解包、实时修补与写入的功能。**任何异常断电、跨版本混刷、镜像不匹配或损坏，均可能导致设备无法开机（Bootloop / 卡第一屏 / 无法进入 Fastboot）。**
>
> 在使用本模块的任何刷写功能前，**请务必先备份当前槽位及对侧槽位的原始分区镜像，并将备份导出至电脑或 U 盘保存**！

---

## 1. 模块简介与工作状态

**Skyward Recovery 助手**（`skyward_helper`）是专为 **Skyward Recovery** 打造的 Root 管理器辅助模块，兼容 **KernelSU / SukiSU Nova / KernelSU Next / APatch / Magisk**，提供：

- **管理器列表原生云端更新**：支持 `updateJson`，可在管理器「模块」列表中直接查看云端版本并触发更新。
- **WebUI 自主更新控制**：WebUI 内置「手动更新模块」按钮与「自动更新」开关（**默认关闭**，更新决策权完全交给用户）。
- **Recovery 安装态校验与刷入**：
  - 自动校验当前设备 `vendor_boot` / `recovery` 分区状态。
  - 支持无本地刷机包时一键获取在线核心套件（`skyward-pack`）并在本机实时修补原分区。
  - 支持自定义 URL 直链下载或本地 `.img` / `.zip` 刷入。
  - 每次刷写前自动备份原始分区至 `/sdcard/SkywardBackups/pre_<partition>_<timestamp>.img`。
- **BCB 重启指令与主题管理**：支持一键重启至 Recovery / Bootloader，以及主题与壁纸预览/应用。

---

## 2. 严格风险声明（必读）

1. **禁止跨版本或跨机型刷入**：
   - 不同系统版本（例如 ColorOS `17.2.200` 与 `17.2.300`）的内核 / DTB / ramdisk 结构可能存在差异，强行跨版本刷入可能导致卡第一屏或触控/显示异常。
   - 请务必核对当前系统版本与目标套件是否一致。
2. **A/B 槽位风险**：
   - 刷写前请确认当前活动槽位（`_a` 或 `_b`），切勿在未备份的情况下连续覆盖两个槽位，否则可能失去一键切槽回退能力。
3. **本机实时修补前提**：
   - 「一键获取在线套件并本机修补」依赖设备当前分区中的原厂镜像结构完整。若当前 `vendor_boot` 已被第三方工具修改损坏，请先恢复官方原厂分区后再进行修补。
4. **Root 权限范围**：
   - 本模块仅在用户于 WebUI 或管理器内主动触发操作时执行脚本，不会在后台静默刷写任何分区。

---

## 3. 机型适配情况

### 实机重点验证机型
| 品牌 | 型号 | 代号 | SoC | 适配分区 / 系统状态 |
| :--- | :--- | :--- | :--- | :--- |
| OnePlus | 一加 6 尊享版 (`PMB110`) | `OP64D7L1` | MediaTek Dimensity (`mt6993`) | 已实机验证 ColorOS `17.2.200` / `17.2.300`；已修复 OLED 低亮度发紫问题 |
| realme | 真我 GT Neo5 240W (`RMX3708`) | `RE5860` | Snapdragon 8+ Gen 1 (`taro`) | 独立 `recovery` 分区；已按 realme UI 7.0 (`16.0.5.1320`) 固件适配，待真机验证 |

### 已有设备配置适配列表（源自 Skyward 主仓库 `devices/*.toml`）
以下机型在 Skyward 主项目中有对应配置定义（刷写前请确认对应机型的构建套件与系统版本匹配）：

| 品牌 | 型号 | 代号 | SoC |
| :--- | :--- | :--- | :--- |
| Xiaomi | Xiaomi 13 | `fuxi` | Snapdragon 8 Gen 2 |
| Xiaomi | Xiaomi 13 Pro | `nuwa` | Snapdragon 8 Gen 2 |
| Xiaomi | Xiaomi 13 Ultra | `ishtar` | Snapdragon 8 Gen 2 |
| Redmi | REDMI K60 Pro | `socrates` | Snapdragon 8 Gen 2 |
| Xiaomi | Xiaomi 14 | `houji` | Snapdragon 8 Gen 3 |
| Xiaomi | Xiaomi 14 Pro | `shennong` | Snapdragon 8 Gen 3 |
| Xiaomi | Xiaomi 14 Ultra | `aurora` | Snapdragon 8 Gen 3 |
| Redmi | REDMI K80 | `zorn` | Snapdragon 8 Gen 3 |
| Xiaomi | Xiaomi 15 | `dada` | Snapdragon 8 Elite |
| Xiaomi | Xiaomi 15 Pro | `haotian` | Snapdragon 8 Elite |
| Xiaomi | Xiaomi 15 Ultra | `xuanyuan` | Snapdragon 8 Elite |
| Redmi | REDMI K80 Pro | `miro` | Snapdragon 8 Elite |
| Redmi | REDMI K90 | `annibale` | Snapdragon 8 Elite |
| Redmi | REDMI K90 Ultra | `warsaw` | Snapdragon 8 Elite |
| Xiaomi | Xiaomi 17 | `pudding` | Snapdragon 8 Elite Gen 5 |
| Xiaomi | Xiaomi 17 Pro | `pandora` | Snapdragon 8 Elite Gen 5 |
| Xiaomi | Xiaomi 17 Pro Max | `popsicle` | Snapdragon 8 Elite Gen 5 |
| Xiaomi | Xiaomi 17 Max | `byron` | Snapdragon 8 Elite Gen 5 |
| Xiaomi | Xiaomi 17 Ultra | `nezha` | Snapdragon 8 Elite Gen 5 |
| Redmi | REDMI K90 Pro Max | `myron` | Snapdragon 8 Elite Gen 5 |
| Redmi | REDMI K100 Pro | `athens` | Snapdragon 8 Elite Gen 5 |
| Redmi | REDMI K100 Pro Max | `songyuan` | Snapdragon 8 Elite Gen 5 |

> 未在上方列出的机型：**请勿**盲目强刷其他机型的 Recovery 镜像。

---

## 4. 救砖指南 (Unbrick Guide)

如刷入后出现无限重启、卡第一屏（Orange State）或无法进入系统，请按以下顺序逐级恢复：

### 方式一：通过 Fastboot 恢复自动备份（首选）
1. 长按 **电源键 + 音量减**（或连接电脑执行 `adb reboot bootloader`）进入 Fastboot。
2. 刷回模块自动备份在电脑/手机 `/sdcard/SkywardBackups/` 的原始镜像（以实际分区名 `vendor_boot` 或 `recovery` 为准）：
   ```bash
   # 刷回当前槽位（示例为 _a 槽，若为 _b 请替换为 _b）
   fastboot flash vendor_boot_a pre_vendor_boot_a_xxxxxxxx.img
   # 或针对使用独立 recovery 分区的机型：
   fastboot flash recovery_a pre_recovery_a_xxxxxxxx.img
   fastboot reboot
   ```
3. 若仅当前槽位异常、对侧槽位仍完好，可先切换活动槽位开机：
   ```bash
   fastboot getvar current-slot
   fastboot set_active other   # 或指定 a / b
   fastboot reboot
   ```

### 方式二：无法进入 Fastboot 时的深度救砖
- **MediaTek（联发科）机型（如一加 6 尊享版 / `OP64D7L1`）**：
  1. 彻底关机后按住音量加/减键连接电脑，使用开源工具 [`mtkclient`](https://github.com/bkerler/mtkclient) 进入 BROM / Preloader 模式。
  2. 将备份的官方原厂 `vendor_boot_a` / `vendor_boot_b`（或 `init_boot` / `boot`）写回对应分区：
     ```bash
     python mtk.py w vendor_boot_a pre_vendor_boot_a.img
     python mtk.py reset
     ```
- **Qualcomm（高通）机型（小米 / REDMI 等）**：
  - 进入 EDL 9008 模式，使用官方线刷工具（MiFlash）或兼容的 EDL 工具刷回官方同版本线刷包中的 `vendor_boot.img` / `recovery.img`。

---

## 5. 开源协议与源码

- 主项目源码：[Gitee (`fenta666/skyward`)](https://gitee.com/fenta666/skyward)
- 模块发布仓库：[GitHub (`fenta4333/skyward_helper`)](https://github.com/fenta4333/skyward_helper)
- 许可证：GNU Affero General Public License v3.0 (`AGPL-3.0`)
