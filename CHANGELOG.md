# 更新日志 (Changelog)

## v1.3.8
- **优化界面切换流畅度（60/120fps 合成层优化）**：
  - 移除切页与弹窗动画中的 `filter: blur(...)`，避免与卡片 `backdrop-filter` 叠加导致移动端 WebView 掉帧。
  - 标签滑动指示器改为纯 GPU `transform: translate3d(...)` 驱动，消除 `width`/`offsetLeft` 引起的布局重排。
  - 精简卡片重入叠加动画并将毛玻璃半径调整为 `14px`（加 `contain: layout style`），切页更跟手顺滑。

## v1.3.7
- **单屏无全局滚动布局**：WebUI 锁定单屏视口（`100dvh` + `overflow: hidden`），主页面不再需要上下滑动；在「刷写」与「外观」内新增紧凑二级胶囊切换（免包修补 / 直链本地 / BCB 卡刷、本地外观 / Gitee 仓库），并将实时日志条停靠在底部。

## v1.3.6
- **完整发布包包含 `bin/skyward-pack`**：因 GitHub 启用了不可变 Release 限制，重新发布 `v1.3.6` 并完整打包 `bin/skyward-pack` 与新版 WebUI。

## v1.3.5
- **WebUI 功能分类与动效全面升级**：
  - 新增吸顶毛玻璃分段导航栏（**概览 / 刷写 / 外观 / 日志**）与底部悬浮实时日志条，功能分区更清晰，减少长页面滚动。
  - 引入滑动标签指示器与方向感转场动画、三态异步按钮（加载扫光 / 成功勾勒 / 失败微震）、分阶段刷写进度条（`#rec-tracker`）、数值滚动、徽章弹跳、弹簧开关与微动网格背景，并完整支持 `prefers-reduced-motion` 降级。
  - 修复部分场景下 `var(--err)` 未定义及跨标签页导入 `.zip` 主题包时的路径输入问题。

## v1.3.4
- **修复 `skyward-pack` 解包 ramdisk 报 `Error: lz4 decode / BlockTooBig`**：在 `skyward-bootimg` 中新增原生 `0x184C2102` legacy LZ4 解码器，支持大于 8 MiB 的压缩块与拼接流，并将编码分块从 8 MiB 调整为 4 MiB 以兼容所有解码器。

## v1.3.3
- **修复 WebUI 更新说明中文乱码**：`onlinePatchRec` 与 `fetchGiteeLatestModule` 解析 Gitee API Base64 内容时改用 UTF-8 解码，修复 `module_notes` 显示为 Latin-1 乱码的问题。

## v1.3.2
- **新增真我 GT Neo5 240W (`RMX3708` / `RE5860`) 适配（待真机验证）**：内置套件新增 `devices/RE5860.toml`（realme UI 7.0 `RMX3708_16.0.5.1320(CN01)`，独立 `recovery` 分区、`oplus_bsp_tp_tcm_S3910` 触控、`qca_cld3_qca6490` Wi-Fi、HIDL `@1.4` `wpa_supplicant`）。
- **修复双分区机型（同时存在 `recovery` 与 `vendor_boot`）一键修补选错分区问题**：`backup_vendor_boot` 与 `self_patch_rec` 改为优先选择 `recovery`，不存在时再回退至 `vendor_boot`。
- **修复 `skyward-pack` 遇到 `system/build.prop` 为软链时报错中断**：重建 Android `arm64-v8a` 版 `bin/skyward-pack`，跳过非普通文件的 `prop` 软链。

## v1.3.1
- **备份目录与修补镜像目录分离**：原始分区备份保留在 `/sdcard/Download/SkywardBackups`，本机修补后导出与系统分享默认存入独立目录 `/sdcard/Download/SkywardPatched`，避免原厂备份与修补镜像混杂。

## v1.3.0
- **修补镜像保存与系统分享**：本机在线修补完成后，支持用户自由选择内部存储目录（或自定义路径）导出保存修补后的 `.img` 镜像，并支持一键调用 Android 系统分享面板将镜像分享至微信、QQ 等应用。

## v1.2.9
- **WebUI 快速重启新增「进 BROM」**：替换/替代面向高通 EDL 的入口，在 WebUI「快速重启」面板与 `skyward-helper.sh` 中新增 `reboot brom` 支持，适配联发科 BROM 深刷场景。

## v1.2.8
- **兼容 KernelSU / SukiSU Nova 不可变 Release 规范**：基于开启 Release immutability 后的仓库重新发布 `v1.2.8`，并同步明确实机验证机型为 **一加 6 尊享版 (`PMB110` / `OP64D7L1`)**。

## v1.2.7
- **新增管理器列表云端更新 (`updateJson`)**：接入 GitHub `updateJson` 与 `module.json` 元数据，支持在 KernelSU / SukiSU Nova / KernelSU Next / APatch / Magisk 模块列表中直接检测云端新版本并更新。
- **完善风险声明、机型适配列表与救砖指南**：在 `README.md` 与 `module.prop` 中补充严格的分区刷写风险提示、已适配机型明细及 Fastboot / `mtkclient` / 9008 救砖步骤。

## v1.2.6
- **WebUI 更新控制交还用户**：新增「手动检测并更新模块」按钮，自动更新开关默认关闭，仅在用户主动开启后才自动执行更新。
- **OP64D7L1 低亮度发紫修复（v1.2.3 套件）**：修正 OLED 低亮度伽马与最小背光映射，解决低亮度发紫问题；兼容 `OP64D7L1` ColorOS `17.2.200` 与 `17.2.300`。
