# SkyCC UI 改版记录

- 记录日期：2026-12-18
- 项目：`/Users/skyone/Documents/Sky CC UI改版`
- 分支：`ui/skyms-style`
- 起点：`a5abee7`（3.3.4 发布提交）
- 终点：`d9749e5`
- 构建方式：`cd "/Users/skyone/Documents/Sky CC UI改版" && zsh build-swift.sh`
- 验证方式：替换 `Sky CC UI改版.app` 后，在 1100×820 与最小宽度 1020×820 下逐页截图检查；最终 DMG 构建校验通过。

## 1. 提交总览

| 提交 | 主题 | 主要文件 |
| --- | --- | --- |
| `f3adfa4` | 按 SkyMS UI 标准改版 SkyCC：页头图标块、渐变侧边栏、卡片与主按钮 | `SkyCCApp.swift`、`Theme.swift`、`SkyMSUIStyle.swift` 及各 View |
| `013f84a` | 侧边栏底部服务状态条改为核心服务卡片并融入退出按钮 | `SkyCCApp.swift` |
| `ed58f45` | 统一卡片内容规范第一批（概览/性能/体检） | `Theme.swift`、`Widgets.swift`、`SystemIdentity.swift`、`MonitorView.swift`、`HealthCheckView.swift` |
| `c5e064e` | 统一开关与按钮体系，修复设备/版本卡片分隔线、竖状电池、实时胶囊和体检按钮 | `SkyMSUIStyle.swift`、`MonitorView.swift`、`SystemTweakCard.swift`、`HealthCheckView.swift` 等 |
| `310582c` | 设置右对齐与版本卡精简，主按钮收缩，概览换关于本机图标，驱动卡紧凑化 | `CapabilityMiscView.swift`、`DriversView.swift`、`SystemIdentity.swift`、`Theme.swift` |
| `cd95b1a` | 统一按钮高度与菜单、渐变版本胶囊、刷新按钮同高，继续灯效与显卡路由卡片改造 | `SkyMSUIStyle.swift`、`DriversView.swift`、`GpuRouteCard.swift`、`RGBView.swift`、`Widgets.swift` |
| `c3205a6` | 驱动页菜单恢复灰底同款按钮，网卡卸载项置灰 | `DriversView.swift` |
| `bc1508e` | 新图标、同色系渐变、状态栏页与标题统一、调色板与风扇电池卡细化 | `SkyPalettePicker.swift`、`Theme.swift`、`Widgets.swift`、`FanRPMCard.swift`、`MonitorView.swift`、`MenuBarStatusView.swift`、`HealthCheckEngine.swift`、`brand/**`、`icons/**` |
| `09ce0c4` | 最窄宽度适配风扇/电池/GPU 卡片，统一卡片底色并重排驱动卡 | `FanRPMCard.swift`、`MonitorView.swift`、`DriversView.swift`、`Theme.swift`、`SystemTweakCard.swift` |
| `d9749e5` | 修正 NVIDIA 驱动身份文案、去掉版本对照底板、风扇卡改双行横条 | `DriversView.swift`、`FanRPMCard.swift` |

## 2. 逐项修改记录

### 2.1 全局视觉语言对齐 SkyMS

**问题**：SkyCC 原有页头、侧边栏、卡片、主按钮与 SkyMS 当前视觉标准不一致。

**修改**：
- 页头引入 44×44 渐变图标块 + 标题/副标题组合，右侧 trailing 固定靠右。
- 侧边栏改为渐变底色，导航项选中态与卡片风格对齐。
- 卡片统一为 16 圆角、半透明控制底、左上高光、渐变描边与柔和阴影。
- 主按钮统一为蓝紫渐变、圆角 7、描边 + 轻投影。

**涉及文件**：`SkyMSUIStyle.swift`、`Theme.swift`、`SkyCCApp.swift` 及各 View 页头调用点。

### 2.2 侧边栏服务状态与退出

**问题**：侧边栏底部原状态条信息零散，退出按钮孤立。

**修改**：底部改为“核心服务”卡片，状态点、运行文案与进度并入卡片，退出按钮融入同一区域。

**涉及文件**：`SkyCCApp.swift`。

### 2.3 卡片内容规范第一批

**问题**：概览、性能、体检页的卡片标题、内嵌分组、间距与图标风格不统一。

**修改**：
- 卡片统一走 `Card(title:)` 标题栏：左侧 3×14 圆角渐变竖条 + 13.5pt semibold 标题。
- 卡片内二级分组改用 `SkyMSSectionLabel`（11pt semibold）。
- 内嵌面板统一为 `skyMSInnerPanel`：10 圆角、3.5% 轻底、6% 描边，无阴影。
- 概览 hero 电脑图标放大，体检页卡片结构重排。

**涉及文件**：`Theme.swift`、`Widgets.swift`、`SystemIdentity.swift`、`MonitorView.swift`、`HealthCheckView.swift`、`HealthCheckEngine.swift`。

### 2.4 开关、按钮、电池与实时胶囊

**问题**：开关与按钮风格不统一；设备卡/版本卡分隔线丢失；电池显示不符合竖状信息布局；实时胶囊与体检按钮样式不统一。

**修改**：
- 新增统一开关 `SkyMSLookSwitchStyle`：开启蓝紫渐变，关闭中性轻底，38×20。
- 按钮体系分为主按钮、次按钮、紧凑按钮、标题栏图标按钮，统一高度与描边。
- 修复设备/版本卡片分隔线。
- 性能页电池改为竖状/更宽图标方案，`100%` 同行显示，`%` 使用白色 12pt。
- 实时状态胶囊、体检按钮套用统一控件样式。

**涉及文件**：`SkyMSUIStyle.swift`、`MonitorView.swift`、`SystemTweakCard.swift`、`HealthCheckView.swift`、`CapabilityMiscView.swift`、`ControlView.swift`、`RGBView.swift`。

### 2.5 设置页与驱动程序卡

**问题**：设置页“状态栏主图标”多余；“玻璃效果”放在普通开关行不够直观；驱动卡版本区冗长、图文层级不清。

**修改**：
- 删除“状态栏主图标”行。
- “玻璃效果”移到“外观与通用”卡标题栏右侧，做成纯图标按钮，开启态使用品牌渐变。
- 配色入口改用自定义调色板。
- 驱动卡紧凑化，按钮与开关统一，版本卡精简。

**涉及文件**：`CapabilityMiscView.swift`、`DriversView.swift`、`ReleaseNotesView.swift`、`SystemIdentity.swift`、`Theme.swift`。

### 2.6 按钮高度、驱动菜单与灯效/显卡路由卡

**问题**：主按钮、标题栏刷新按钮、版本胶囊高度不一致；驱动页多个“重新安装”样式混杂；继续灯效与显卡路由卡视觉不统一。

**修改**：
- 所有渐变主按钮统一 24pt 高；标题栏刷新按钮与胶囊同高；`SkyMSLookHeaderButtonStyle` 定为 22×20。
- 版本胶囊在渐变模式下按色系渐变。
- 驱动页三个“重新安装”统一为灰底菜单样式；“卸载驱动…”保留但置灰。
- 灯效继续卡、显卡路由卡套用统一按钮/胶囊样式。

**涉及文件**：`SkyMSUIStyle.swift`、`DriversView.swift`、`GpuRouteCard.swift`、`RGBView.swift`、`Widgets.swift`。

### 2.7 驱动页菜单最终样式

**问题**：菜单按钮一度改成非灰底样式，与页面其他按钮不协调；网卡卸载项仍像可点击主操作。

**修改**：恢复灰底同款按钮；网卡“卸载驱动…”置灰保留。

**涉及文件**：`DriversView.swift`。

### 2.8 图标、渐变、状态栏页、调色板与风扇/电池细化

**问题**：
- 旧应用图标与 SkyCC 新版视觉语言不一致。
- 色条从蓝到灰（透明度衰减），不符合“同色系渐变”预期。
- 状态栏页四卡标题小于全局卡片且没有渐变竖条。
- 系统原生调色板与整体风格不搭。
- 风扇卡双大圆环空旷；电池图标偏窄、`%` 发灰。
- 体检中心 N 卡名称带 `(NVK...)` 后缀且过长。
- Win 键锁定警示文案与实际行为不符。

**修改**：
- 替换 `SkyCC-macOS-Icon.zip`：应用图标 iconset/icns、`brand/**`、菜单栏三套 `icons/MenuSIcon*.png`（取 36@2x，逻辑 18）；页面、启动参数、资源名保持不变。
- 新增 `Color.skyHueGradient(startPoint:endPoint:)`：HSB 保持色相，只变化饱和度/明度，不再透明度衰减成灰；应用于 `MiniBar`、`Chip(filled:)`、`StackedBar`、电池液柱、风扇负载条、存储条。
- 状态栏页改名为“状态栏”（侧边栏、页头、页面标题一致），4 张卡改用全局 `Card(title:)`。
- 新增 `SkyPalettePicker.swift`：32 个精选色 + 当前 hex，7 列 22×22 色块 popover；替换 RGB palette、brush、lightbar color、设置页配色处原生 `ColorPicker`。
- 电池图标加宽（68→86→96，电池帽 22→30→36），`100%` 单行，`%` 改白 12pt。
- 体检中心新增 `HealthChecks.systemReportNvidiaName()`（`/usr/sbin/system_profiler SPDisplaysDataType -json`），`normalizedGPUName()` 去掉 `(NVK...)` 并在 `Max-Q` 后截断；`nvidiaDisplayName(fallback:)` 优先系统报告、回退 Metal 名；CUDA 与 NVENC/NVDEC 卡统一显示 `NVIDIA GeForce RTX 2070 Super with Max-Q`。
- Win 键锁定警示改为“会触发睡眠，目前有BUG”。

**涉及文件**：`Theme.swift`、`Widgets.swift`、`SkyPalettePicker.swift`、`RGBView.swift`、`CapabilityMiscView.swift`、`MenuBarStatusView.swift`、`FanRPMCard.swift`、`MonitorView.swift`、`OverviewView.swift`、`SystemIdentity.swift`、`SystemTweakCard.swift`、`HealthCheckEngine.swift`、`SkyCCApp.swift`、`brand/**`、`icons/**`。

### 2.9 最窄宽度适配、卡片底色统一与驱动卡重排

**问题**：
- 窗口拉到最小宽度时风扇卡内容被截断/空洞。
- 电池 `100%` 换行。
- GPU 卡遥测列被隐藏或标签不全。
- 灯光矩阵页各卡片底色看起来不一致。
- 驱动组件页文字缩小但排版未变，箭头位置漂移、内容偏空。

**修改**：
- 风扇卡重建为适配窄宽度的结构（后续在 `d9749e5` 最终定为双行横条）。
- 电池 `100%` 保持单行；图标继续加宽。
- GPU 遥测改为 6 列 `telemetryGrid`：`HStack` 间距 6，标签 10pt、值 12.5pt，配合 `minimumScaleFactor`，标签全部可见；底部 iGPU/dGPU 摘要在宽度 <400 时隐藏型号名，保留显存条/百分比/容量数字。
- `GlassCardSurface` 普通路径不透明度提高：dark `0.70/0.46 → 0.90/0.82`，light `0.84/0.68 → 0.94/0.88`，解决灯光矩阵页卡片底色不一致；玻璃模式维持原有 Liquid Glass 分支。
- 驱动页版本对照重排，箭头固定到版本对照中间。

**涉及文件**：`FanRPMCard.swift`、`MonitorView.swift`、`DriversView.swift`、`Theme.swift`、`SystemTweakCard.swift`。

### 2.10 NVIDIA 身份、版本对照底板与风扇卡最终版

**问题**：
- 驱动身份写成“官方独显驱动”不准确。
- 版本对照区三处内嵌底板显得厚重。
- 风扇卡两列面板内部出现大空白。

**修改**：
- NVIDIA 身份文案改为 `NullMoth 第三方驱动 fork 修改版`，补充组件行 `NVRM / NVAccel / NVMTLDriver.bundle`。
- 版本对照区三处内嵌底板全部去掉；`versionBlock` 17pt、去掉 `minWidth 88`，箭头固定在中间。
- 新增 `identityLine` 身份说明行。
- 风扇卡最终改为 CPU/dGPU 上下两行横向 `skyMSInnerPanel` 面板：左侧图标 + 名称 + 温度胶囊，右侧大号 RPM + 单位；下方接渐变负载条与“占空 / 满速 6000 RPM”；去掉固定 `minHeight/Spacer`，窄宽度不换行、无空洞。

**涉及文件**：`DriversView.swift`、`FanRPMCard.swift`。

## 3. 验证记录

- 每批修改后执行 `zsh build-swift.sh`，构建成功。
- 替换 `Sky CC UI改版.app` 并激活窗口后截图检查。
- 重点验证截图（本地临时文件，非交付物）：
  - 概览：`/tmp/skycc_r5_overview2.png`
  - 性能页上下屏：`/tmp/skycc_r5_perf_top.png`、`/tmp/skycc_r5_perf_bottom2.png`
  - 设置页：`/tmp/skycc_r5_settings.png`
  - 状态栏页：`/tmp/skycc_r5_status.png`
  - 体检中心刷新前后：`/tmp/skycc_r5_health_top.png`、`/tmp/skycc_r5_health_refresh.png`
  - 自定义调色板：`/tmp/skycc_r5_palette2.png`
  - 最终 1100 宽性能/驱动页：`/tmp/r17_perf.png`、`/tmp/r17_drivers.png`
  - 最窄 1020 宽适配：`/tmp/r16_perf_narrow_top.png`、`/tmp/r16_perf_narrow_bottom.png`、`/tmp/r16_narrow_bottom.png`、`/tmp/r16_light.png`、`/tmp/r16_drivers.png`

## 4. 注意事项

- 体检中心 N 卡名称变更后，旧缓存可能仍显示旧文案，需要重新体检刷新。
- 性能页首次打开可能弹出定位授权（Wi-Fi SSID），与 UI 改版无关，点“不允许”不影响验证。
- 玻璃皮肤分支与普通卡片分支并存，修改卡片外观时必须同时确认 `SkinCenter.shared.isGlassActive` 两条路径不相互污染。
- `Sky CC UI改版.app` 与 DMG 为验证产物，不纳入 Git；图标和源码在提交 `bc1508e`、`d9749e5` 中。