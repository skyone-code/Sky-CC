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

### 2.11 概览页 / 性能监测页卡片重构定稿（2026-12-18）

**问题**：
- 旧卡片沿用早期内嵌面板 / 2×2 小块结构，概览身份卡视觉与 hero 条不搭配，本机卡重复显示 `MacBookPro16,1`。
- 存储卡把容量卷当网速展示下载/上传速度；SMART 两盘竖排占空间。
- 性能页卡片信息拥挤且底部边距不一致；GPU 引擎/遥测各占一大块、核显与独显摘要分散；风扇卡空、电池图形背面有多余面板框；网络多接口撑高卡片。

**修改**：
- `Theme.Card` 增加 `contentPadding`（默认 18，性能页统一 16）并让根视图 `maxHeight: .infinity`，配合 `gridEqual()` 撑满 Grid 行高；`SkyInfoRow` 调整为 28pt 图标块 + 右对齐主/副值。
- **概览页**：hero 统计改四个独立淡底描边块；设备 / 系统双列身份卡改为扁平 5 行（设备：处理器/图形短型号/内存/启动卷/显示器；系统：系统版本/构建版本/序列号/启动时间/系统状态）；存储卡去掉下载/上传速度，卷行改挂载点 + 设备/文件系统胶囊 + 6pt 渐变容量条，SMART 区最多两块盘并排一行、单盘占满。
- **性能监测页**：
  - CPU：标题 badge 为型号 + 实时频率，右侧 `6 核 / 12 线程`；主行加频率/温度/功耗胶囊；线程改 4×3、7pt 条、内边距 10；核心温度去掉标题与条形，改 `C0–C5` 六个着色胶囊。
  - GPU：标题 badge 为完整独显型号 + 降频徽标，右侧 `第三方驱动`；中部去掉两个小标题，左侧 2×2 引擎（7pt 条）与右侧 3×2 遥测（8.5/11pt）等高；底部两行摘要（RTX 仅显存；Intel 核显利用率 + 显存，等宽两列 + 4pt 满宽薄条）。
  - 内存：曲线 + 10pt 分段条 + 四色图例/压力状态 + 底部 4 项等宽并排面板。
  - 网络：速率面板 + 双曲线 + 单行主接口；`全部 N 个接口 ›` 胶囊按钮用 popover 展开全部非回环接口，不改变卡片高度。
  - 风扇：`SkyRingGauge` 74pt 圆环居中 + 中间 27pt RPM（`minimumScaleFactor(0.55)` 防止窄宽截断）+ 右侧分隔线后两列右对齐 15pt 统计（最高 / 占空比）；去掉温度、最低、静音与下方条。
  - 电池：去掉背板框，电池图形直接放在卡片底色上（86pt 宽 + 内部白色百分比）；右侧 2×2 指标面板 + 三行详情面板（满充容量按电压换算 Wh，缺失回退 mAh）。
- 新增 `SkyRingGauge`（`Widgets.swift`）；性能页曲线统一 `sparkBox` 作为弹性区吸收行高差，底部内容距卡片边沿统一 16+1pt。
- 文档同步：`SkyCC-UI设计规范.md` 补充概览页 / 性能页卡片定稿规范与反模式清单。

**涉及文件**：`Theme.swift`、`Widgets.swift`、`OverviewView.swift`、`SystemIdentity.swift`、`MonitorView.swift`、`FanRPMCard.swift`、`docs/SkyCC-UI设计规范.md`、`docs/SkyCC-UI改版记录.md`。

### 2.12 卡片细节修正、侧栏透底与性能优化（2026-12-18）

**问题**：
- 卡片改为实色渐变后失去原本半透明透视；所有卡片底部比固定内边距多出一截。
- 线程条 / GPU 引擎条 7pt 偏粗；风扇圆环上下贴边，且“最高”实际就是实时转速。
- 概览 hero 条在最小宽度折成两行，图标带底板。
- macOS 26 系统给侧栏自动套 Liquid Glass 外壳与背板，挡住自定义背景图且耗性能；实时页较卡。

**修改**：
- `Theme.swift`：`GlassCardSurface` 普通路径改为单层半透明控制底（dark 0.84 / light 0.90）+ 0.8pt 轻描边，去掉多层渐变与阴影；`Card` 去掉尾部 `Spacer`，消除 VStack spacing 多出的 13pt 底边距；新增 `SidebarSystemChromeClearer` 隐藏 `NSBlurryAlleywayView` 并把系统侧栏 `NSContainerConcentricGlassEffectView` 设为 `.clear` + 清 tint。
- `SkyCCApp.swift`：侧边栏挂 `.sidebarClearSystemChrome()`；应用自己的玻璃模式仍走 `sidebarGlassPanel()`。
- `SystemIdentity.swift`：`MonitorHeroBar` 改为始终单行；图标去底板放大为 50×40，名称 16pt 可缩放，Chip 紧凑 9.5pt，统计块最小宽 60 且整体不压缩。
- `MonitorView.swift`：线程条与 GPU 引擎占用条由 7pt 改为 5pt；移除电池液柱与百分比阴影。
- `FanRPMCard.swift`：圆环 74→60pt 并在自身框内居中；去掉重复的“最高”列只保留占空比；移除每秒隐式动画。
- `SkyMSUIStyle.swift`：`skyMSInnerPanel` 改为单色淡底 + 单色描边，去掉渐变叠层。

**涉及文件**：`Theme.swift`、`SkyCCApp.swift`、`SystemIdentity.swift`、`MonitorView.swift`、`FanRPMCard.swift`、`SkyMSUIStyle.swift`、`docs/SkyCC-UI设计规范.md`、`docs/SkyCC-UI改版记录.md`。

### 2.13 窄宽度自适应、风扇温度与卡片同侧栏透明（2026-12-18）

**修改**：
- `SystemIdentity.swift`：hero 电脑图标无底板放大到 68×54。
- `MonitorView.swift`：CPU 主行去掉频率胶囊，数值/百分号/标签加 `fixedSize` 防换行；核心温度胶囊用 `ViewThatFits` 自适应（放不下 `C0` 标签时只显示温度值）；GPU 引擎百分比 `fixedSize` 防跳到第二行、键名最小缩到 0.55；`sparkBox` 给标签预留顶部 13pt，曲线不再压住“内存占用 / 上下行 · 60 秒”。
- `FanRPMCard.swift` / `Widgets.swift`：圆环 60→54pt、描边加粗到 `size*0.095`、环内文字缩小；右侧改为“温度 + 占空比”，温度取 `store.live.temp_cpu/temp_gpu` 并按温度着色。
- `Theme.swift`：`GlassCardSurface` 普通路径改用 `skin.bgColor.opacity(0.22/0.26)` + 轻描边，与侧边栏同一套透明逻辑；默认不需要玻璃模式，玻璃开关保持原样。

### 2.14 默认无 Liquid Glass：系统玻璃侧栏样式复刻 + 低模糊半透（2026-12-18）

- `SkyCCApp.swift`：移除默认 `NavigationSplitView`（macOS 26 会自动给侧栏套 `NSContainerConcentricGlassEffectView`），改为 `HStack` 自绘侧栏（232pt）+ 详情区；保留侧栏折叠按钮与收起态。
- 侧栏面板按系统玻璃参考截图复刻：圆角 22pt 内嵌圆角面板（左 9 / 右 3 / 上下 8）、导航与底部状态条左右 18pt 内距；默认路径为淡本色 + 白色柔光 + 细描边，**不使用 `glassEffect` / `NSGlassEffectView`**。应用自有「玻璃模式」开关与 `.sidebarGlassPanel()` / `GlassCardSurface` 玻璃分支保持原样。
- `Theme.swift`：新增 `BackdropBlur.lowBlur`（Core Image 预计算一次，运行期零额外滤镜）；自定义背景图在默认模式下改为 4pt 低强度模糊，侧栏与卡片共用透出，解决之前 `ultraThinMaterial` 模糊过重且吃性能的问题。卡片非玻璃路径恢复淡本色半透底（深 0.22 / 浅 0.26）+ 0.8pt 细描边。
- `MonitorView.swift`：GPU 卡片窄宽修复——标题旁型号改用简短名；底部两张 GPU 行改成「左型号 + 右指标」同一行、进度条独立一行，显存改用紧凑格式（`0.3 / 8.0 GB`），核显名省略 `Intel ` 前缀；1020 最窄宽度下无省略号、字全可读。
- 最窄宽度（窗口 1020×732）实测截图：`/tmp/skycc_sim_ov.png`、`/tmp/skycc_sim_perf.png`；系统玻璃参考截图：`/tmp/skycc_ref_sidebar_ov.png`。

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
- 2026-12-18 卡片定稿构建复核（`zsh build-swift.sh` 退出码 0，DMG 校验通过）：
  - 概览页顶部与存储卡底部：`/tmp/skycc_ov_top_new.png`、`/tmp/skycc_ov_bottom_new.png`（双列身份卡、6 卷存储条、两块 NVMe SMART 并排正常）
  - 性能页顶部与底部：`/tmp/skycc_perf_new_top.png`、`/tmp/skycc_perf_new_bottom.png`（核心温度 C0–C5 胶囊完整、风扇 `CPU 风扇 / dGPU 风扇` 与 27pt RPM 无省略、网络主接口 en2 选出 IPv4）
  - 网络接口弹窗：`/tmp/skycc_perf_popover.png`、`/tmp/skycc_perf_popover_full.png`（13 个接口可滚动，不改变卡片高度）

- 2026-12-18 第二轮构建（`zsh build-swift.sh` 退出码 0，DMG 校验通过）复核：
  - 概览 hero 在 1100 宽保持单行、图标无底板放大；侧栏与详情共享自定义背景图（无系统蒙层）；卡片恢复半透明透视。
  - 性能页线程条 / GPU 引擎条收细到 5pt、卡片底部统一内边距、电池阴影已去除。
- 2026-12-18 第三轮构建（`zsh build-swift.sh` 退出码 0，DMG 校验通过）：默认无 Liquid Glass 侧栏圆角模糊面板复刻完成；1020×732 最窄宽度下概览、性能两页文字清晰，GPU 核显/独显显存与利用率不再截断。

## 4. 注意事项

- 体检中心 N 卡名称变更后，旧缓存可能仍显示旧文案，需要重新体检刷新。
- 性能页首次打开可能弹出定位授权（Wi-Fi SSID），与 UI 改版无关，点“不允许”不影响验证。
- 玻璃皮肤分支与普通卡片分支并存，修改卡片外观时必须同时确认 `SkinCenter.shared.isGlassActive` 两条路径不相互污染。
- `Sky CC UI改版.app` 与 DMG 为验证产物，不纳入 Git；图标和源码在提交 `bc1508e`、`d9749e5` 中。
## 2026-12-18 2.15 侧栏恢复 / 卡片模糊底板与可读性 / 构建提速
- 侧栏：撤销 `UIDesignRequiresCompatibility`（该兼容模式会让 macOS 26 回退成占满左侧的旧式侧栏）；恢复 macOS 26 原生 `NavigationSplitView` 浮动圆角玻璃侧栏（77c7557 基线 + `sidebarClearSystemChrome`）。
- 卡片：沿用自绘侧栏的模糊底板（圆角 22，4pt 预模糊背景 + 0.8pt 细描边），移除卡片阴影降合成开销。
- 可读性：自定义背景图时卡片本体加深（深色 0.58、浅色 0.76）；深色模式柔光由白色改为黑色（有图 0.18 / 素色 0.12），浅色模式保留白色柔光。
- 布局：iGPU 紧凑格式 `0.2/1.4GB`，GPU 引擎/遥测固定 78 高对齐；CPU 线程窄宽（单元格 <96pt）隐藏尾部百分比，保留 T 标签与 5pt 线粗；卡片圆角 22。
- 构建：`swiftc` 真实编译错误不再当作超时重试 3 次；mcutil / SkyCCHelper / kext 加源码哈希缓存，UI 迭代跳过重复编译（本轮实测 7m49s → 6m37s，主程序单次 -O 编译仍约 5~6 分钟，为最大耗时项）。

## 2026-12-18 预览壳与材质变量统一
- 新增独立调色预览壳：`tools/SkyCCPreview.swift` + `tools/build-preview.sh`，产物 `/tmp/skycc-preview/SkyCC Preview.app`，单文件编译约 3–4 秒（区别于正式包 swiftc -O 约 5–6 分钟）。默认纯色背景、卡片与侧栏共用同一组底色/柔光滑杆，可切浅色、加载图片或输入参数；`PV_KILL=backdrop/portal/casdf/white/kvc` 可逐项测试侧栏系统图层，`PV_DUMP=1` 导出图层树到 `/tmp/pv_dump.txt`。
- 纯色背景实测：同一组参数（底色 0.20 / 柔光 0.08）下，侧栏与卡片截图采样像素完全相同（均为 RGB 22,23,24）。说明两者深浅不一致并非系统玻璃额外提亮，而是正式代码里侧栏（0.38/0.06）与卡片（0.24/0.02）用了两套参数。
- 正式 `Theme.swift`：`cardBaseOpacity` / `cardGlowOpacity` 改为直接复用 `baseOpacity` / `glowOpacity`（有图深色 0.38/0.06，默认深色 0.20/0.08；浅色同侧栏），卡片 `hasImage` 判定也补上 `sidebarImage != nil`，不再维护两套数值、不新增设置项。
- 重要排坑：`NSContainerConcentricGlassEffectView` 内的 `SDFPortalLayer` / `CASDFLayer` 同时承载侧栏内容，把这些图层 opacity 置 0 会把整个侧栏内容一起藏掉（正式版与预览壳均复现）。已从 `SidebarSystemChromeClearer` 移除 `killBackdrop`，只保留隐藏 `NSBlurryAlleywayView` + `NSGlassEffectView.style = .clear / tintColor = .clear`；侧栏内容恢复正常，与卡片同参数后观感一致。
- 构建日志：`/tmp/skycc_build9.log`（统一参数，已挂载前验证时发现侧栏被 killBackdrop 隐藏）、`/tmp/skycc_build10.log`（移除 killBackdrop 后 BUILD_EXIT=0），验收截图 `/tmp/skycc_unify2_ov.png`。

## 2026-12-18 多色纯色底定位侧栏提亮根因并统一参数
- 预览壳改为与正式版一致的结构：整窗纯色/图片铺在 NavigationSplitView 外层，侧栏透明、只叠底色+柔光；这样复现了「侧栏比卡片浅」。
- 中灰 #808080 纯色底采样：未处理时侧栏 RGB 88 vs 卡片 74，差 +14；根因是 macOS 26 侧栏玻璃容器内的 `CABackdropLayer` 仍带提亮。
- 逐图层验证：只把 `CABackdropLayer.opacity = 0` 后，中灰底侧栏/卡片都 74；红色 #c0392b 都 (104,40,30)；蓝色 #2e5aac 都 (33,52,97)；亮色 #d8dde3 都 (126,129,132)，且侧栏导航内容完整保留。`SDFPortalLayer`/`CASDFLayer` 不能动（会隐藏侧栏内容）。
- 正式 `SidebarSystemChromeClearer` 现在只清理 `CABackdropLayer`（带 CATransaction 禁用动画），并保留隐藏 `NSBlurryAlleywayView` + `.clear/.clear tint`。
- `SurfaceFilmTone` 去掉自定义背景/默认背景分支：统一深色 底色 0.38 / 柔光 0.06，浅色 0.66 / 0.16；卡片与侧栏复用同一组函数与同一描边透明度（深色 0.20 / 浅色 0.68），不再维护两套参数。
- 构建日志：`/tmp/skycc_build12.log`（BUILD_EXIT=0）；验收截图 `/tmp/skycc_final_ov4.png`；多色验证图 `/tmp/pvc_c0392b.png` 等。

## 2026-12-18 2.16 体检中心卡片重构（与概览/性能页同语言）
- `HealthCheckView.swift` 概览摘要：外框换成圆角 22 `GlassCardSurface`（内距 16）；原单行统计文案改为彩色统计胶囊（通过/失败/未启用/不适用/信息/跳过/待检），原 `statLine` 保留到 `.help()`。
- 四张检测卡（NativeVT / NVDEC / CUDA / 无线生态）和驱动组件卡统一用 `Card(title:icon:tint:contentPadding:16, ...)`：28pt 渐变小图标（display/play.rectangle/cpu/wifi/shippingbox），内容内距 16。
- 设备身份条、CUDA 四宫格、无线生态两列 tile 的内层圆角由 10 提为 12，tile 内距 10→11；`CheckRow` 名称字号 11.5→12、行垂直内距 2→5，NativeVT/NVDEC 条目间加 1pt 0.08 分隔线；NVDEC 仍隐藏内部前提项 `nvdec.gpu`。
- 无线生态 tile 摘要由单行改为最多三行（`.fixedSize(vertical:)`；设备身份条保持两行），1020 最窄宽度下 `Status: Connected · PHY Mode · Channel · Transmit Rate` 完整换行显示，蓝牙固件摘要也不再截断。
- 驱动组件卡仍按 NVIDIA/网卡分组、实时状态不计分；footer 改两行（统计+零提权说明 / v1 范围说明），避免 1020 宽被截断。
- 构建日志：`/tmp/skycc_build13.log`（首次因 ViewBuilder 内 switch 编译失败，提取 `cardSymbol(_:)` 修复）、`/tmp/skycc_build14.log` 至 `/tmp/skycc_build16.log`（无线摘要换行迭代）。
- 最窄 1020×732 实测截图：`/tmp/hc_final_top.png`（顶部概览 + NativeVT/NVDEC + CUDA）、`/tmp/hc_final_bottom2.png`（无线生态 + 驱动组件 + footer）。
- 验证排坑：`open -n staging.app` 会启动新实例但不一定带窗口，需再 `open staging.app` 唤出窗口；同时确认运行进程路径是 `/tmp/mc-build/stage/...` 而非 `/Applications/...`，避免截到旧版。


## 2026-12-18 2.17 无线生态卡重排 + 状态栏页重构 + 切页性能
- 无线生态卡（`HealthCheckView.swift`）：旧的两列等宽 tile 因文本长短不一导致起始线错位；改为「全宽 Wi-Fi 链路摘要条（5 个等宽指标：状态 / PHY 模式 / 信道 / 频段 / 速率，竖线分隔）+ 全宽 Wi-Fi 驱动在位行 + 2×2 固定最小高 76 状态格（蓝牙固件 / AWDL / 隔空投送 / 接力前提）」。每个格子内置 28pt 图标块，label/value 左对齐，保留点击展开明细与 `.help`。`parseWFLink` 解析驱动原始行；蓝牙图标使用有效 SF Symbol `wave.3.right`。
- 状态栏页（`MenuBarStatusView.swift`）：按预览壳定稿重做——页头右侧「已启用 N 项」实时计数胶囊；顶部全宽「菜单栏预览」卡（实时同步指示 + 真预览自动换行 + 说明）；CPU / GPU 两张全宽卡改为 2 列 `LazyVGrid` 开关磁贴（图标 28×28、标题、等宽采样来源小字、右侧渐变开关，整块可点，开启态蓝色描边），芯片/功能分组更清爽；底部 `EqualHeightHStack` 并排「内存与硬盘」「网速」等高卡片；硬盘区拆为独立 `MenuBarDiskSection` 仅订阅磁盘快照，避免每秒重算整页磁贴。开关仍通过原 `@AppStorage` key 持久化并发送 `MenuBarMonitors.iconsChanged`。
- 切页性能（`SkyCCApp.swift`）：`RootView.body` 不再读取 `page` / `detailPage`，拆出 `SidebarPanel`（仅读 page）与 `DetailHost`（仅读 detailPage），路由统一走 `route(to:)`，保留「侧栏先翻、详情下一拍」的两笔事务策略，避免每次切页连续两次整棵 RootView（NavigationSplitView + 侧栏 + 详情）重算。
- 体检中心 `onAppear` 的驱动组件扫描改后台 `Task.detached`：`NvidiaUpdate.components()` 首次会同步跑 `kmutil showloaded`，不再阻塞切页主线程。
- 构建：`/tmp/skycc_build17.log`（主程序一次通过，DMG 校验通过）。
- 最窄 1020×732 验收截图：`/tmp/next_health_wireless_full.png`（无线生态新布局）、`/tmp/next_status_top.png`（状态栏上半屏）、`/tmp/next_status_bottom.png`（状态栏下半屏等高卡片）。

## 2026-12-18 2.18 剩余页面统一到 Next 卡片语言（控制 / 灯光 / 驱动 / 设置）
- 设备控制（`ControlView.swift`）：页头改为状态胶囊（散热档 / 功耗档 / 基准模式）；五张卡统一 `Card(icon:tint:contentPadding:16)` 头部（无线连续互通相机、显卡白名单、散热模式、风扇控制、电池充电阈值）。散热模式的两个开关改为与状态栏同款「图标块 + 标题 + 右侧开关」磁贴（开启态蓝色描边）；风扇控制「控制方式」、手动档位区、自动模式说明各自收进 `skyMSInnerPanel(radius:12)` 内嵌面板；充电阈值做成内嵌面板（大号百分比 + 快捷档位 + 滑条），到达状态放页头胶囊。
- 灯光矩阵（`RGBView.swift`）：四张卡统一显式图标/色调/16 内边距与状态胶囊——键盘灯效（已开启/已关闭）、海岸灯（多彩轮换/固定色/已关闭）、AP 心跳（AP 在线/离线）、键盘设备（ITE 8291 · 048D）；卡片结构不变，保留逐键投影与原有交互。
- 驱动组件（`DriversView.swift`）：页首新增「环境总览」卡，5 块等高磁贴（NVIDIA / 网卡驱动 / CUDA 底座 / llama / PyTorch）展示已装版本、状态点与「N/5 已安装」「N 项可更新」胶囊；驱动/组件分组改为带图标与项数胶囊的分组头；NVIDIA/网卡/三张组件卡统一显式图标（cpu/wifi/square.stack.3d.up.fill/brain/flame.fill）、色调与 16 内边距。
- 设置（`CapabilityMiscView.swift`、`SystemIdentity.swift`、`SystemTweakCard.swift`）：页头加 Build 胶囊；版本 / 外观与通用 / 自定义背景 / 系统与启动参数 / 系统调整卡统一显式图标与状态胶囊（已设置 / 无启动参数 / FastSwitch），内容内边距统一 16。
- 类型检查：`/tmp/skycc_typecheck18.log`（TC_EXIT=0；顺手修复 `HealthCheckView` 后台组件扫描中 `NetworkUpdate.component` 返回可选值的映射）。
- 构建：`/tmp/skycc_build18.log`（BUILD_EXIT=0，DMG 校验通过）。
- 1020×732 验收截图：`/tmp/r18_control_top.png`、`/tmp/r18_control_bottom.png`、`/tmp/r18_rgb_top.png`、`/tmp/r18_drivers_top.png`、`/tmp/r18_settings_top.png`。

## 2.19（2026-12-18）侧栏提亮常驻清理 + 控制/灯光/驱动/设置卡片内部重设计（build20/21）

- 侧栏提亮回归根因：切页隔离后 `RootView` 不再每页整棵重建，`SidebarSystemChromeClearer.ProbeView` 原来只在 `viewDidMoveToWindow`/`scheduleApply` 后 0.08s/0.45s 各清一次；系统在切详情页时若重建侧栏玻璃容器，`CABackdropLayer` 就漏清。改为 `keepTimer` 每 0.3s 常驻复扫 + 窗口出现后 0.35s 追加一次，只命中 `CABackdropLayer` 置 opacity 0，不碰 `SDFPortalLayer`/`CASDFLayer`。曾在 `layout()` 里复扫导致主线程重入卡死，已撤掉，定时器方案工作正常。
- 控制页：散热档位/系统功耗设置由分段条改为三张 `modeTile` 选择磁贴（图标 + 标题 + 说明 + 选中勾）；旧 `perfSegmented/perfSegment` 删除；电池充电阈值改为 78pt 环形电量表 + 快捷百分比 + 滑条。
- 灯光页：页首新增「灯光总览」4 指标磁贴（键盘灯/亮度/海岸灯/AP 心跳）；键盘灯、海岸灯、睡眠展示、AP 心跳开关全部改为 `rgbControlTile` 面板；海岸灯模式改为 `rgbChoiceTile` 二选一磁贴；设备信息卡 9 项改为 5 列内嵌指标格（带图标）。
- 驱动页：`versionBlock` 由裸文本块改为内嵌面板磁贴（minWidth 112，已安装 → 最新结构保留）。
- 设置页：版本卡改为「Logo/版本内嵌面板 + 硬件后端/运行系统/机型三张信息磁贴」；外观改为三张 `appearanceTile`（随系统/浅色/深色），配色行与开机自启动行改为内嵌面板控制磁贴；BootArgs 卡改为 2×2 系统信息磁贴 + BOOT ARGS 代码面板（带项数胶囊）。
- 系统调整卡：`MiscToggleRow` 改为内嵌面板磁贴，新增 `icon`/`tint` 参数（触控板/ Fn 锁 / 接电自动开机 / Win 键锁定）。
- build20/21 均 BUILD_EXIT=0、DMG VALID；类型检查 `/tmp/skycc_typecheck19/21.log` 通过。截图：`/tmp/r20_control_top.png`、`/tmp/r21_control_bottom.png`、`/tmp/r21_rgb_top.png`、`/tmp/r21_drivers_top.png`、`/tmp/r21_settings_top.png`。

## 2.20（2026-12-18）紧凑密度 + 侧栏/卡片统一提亮（build22）

- 侧栏性能：删除 `SidebarSystemChromeClearer.ProbeView` 的 0.3s 常驻 `keepTimer` 与 `killBackdrop` 递归遍历，不再周期性扫窗口视图树/图层树；仅保留进入窗口/更新时的一次性去玻璃染色。
- 统一提亮：`SurfaceFilmTone.cardLiftOpacity(isDark:)` 新增（深色 0.065 / 浅色 0.04），在 `GlassCardSurface` 的同一个 Shape 内追加白色提亮层，让卡片底板与侧栏系统底板深浅对齐；未新增设置项。
- 紧凑密度：参考 Clarity/Cloudscape 的 compact density（缩小组件内边距、间距与最小高度）与 Fluent 4px 网格：
  - `Card` 默认内边距 18→14、标题区行距 13→9、图标 28→26、标题 14.5→14；所有页面卡片 `contentPadding: 16`→`12`。
  - 页面顶层间距 14→10、页面外边距 22→16、等高卡间距 14→10。
  - `modeTile` 由竖向大磁贴改为横向紧凑磁贴（minHeight 74→42，图标 28→24）；充电环 78→68。
  - 灯光总览磁贴 82→64、控制磁贴/二选一磁贴/设备指标格分别压到 26 图标、40 高、42 高；设备格 5 列间距 8→6。
  - 驱动环境总览磁贴 76→58；无线生态状态格 76→62；状态栏开关磁贴 48→42；设置信息磁贴 50→42；系统调整开关行 26 图标 + 7pt 纵向内边距。
- 验证：类型检查 `/tmp/skycc_typecheck22.log` TC_EXIT=0；构建 `/tmp/skycc_build22.log` BUILD_EXIT=0、DMG VALID。
- 截图：`/tmp/r22_overview.png`、`/tmp/r22_control_top.png`、`/tmp/r22_control_bottom.png`、`/tmp/r22_rgb_top.png`、`/tmp/r22_drivers_top.png`、`/tmp/r22_settings_top.png`。

## 2.21（2026-12-18）设置版本卡去掉运行系统 + 灯光页双列宽度自适应（build23/24）

- 设置版本卡：删除「运行系统」信息磁贴，只保留硬件后端与机型。
- 灯光页宽度：`RGBRowLayout` 原来把右列写死 340pt（`trailingWidth`），窗口拉宽后右列不变、左右卡宽差越来越大；改为 `trailingFraction: 0.5` 按可用宽度等比分配，左右两列等宽且随页面宽度自适应；`sizeThatFits` 也用比例拆分计算高度。
- 验证：`/tmp/skycc_typecheck23.log`、`/tmp/skycc_typecheck24.log` 通过；`/tmp/skycc_build23.log`、`/tmp/skycc_build24.log` BUILD_EXIT=0、DMG VALID。
- 截图：`/tmp/r24_rgb_wide.png`（1320×800 宽窗灯光页等宽两列）、`/tmp/r24_settings_wide.png`（版本卡无运行系统）。

## 2.22 build25（2026-12-18）卡片底部留白 + 页头胶囊统一
- 问题根因：`Card` 结尾 `.frame(maxWidth: .infinity, maxHeight: .infinity)` 会吃满父容器给出的高度（灯光页外层 `.frame(minHeight: geo.size.height)`、设置/状态栏 `EqualHeightHStack` 等高行），内容顶在顶部导致底部空出一截。
- 修复：
  - `Theme.Card` 改为自然高度：`.frame(maxWidth: .infinity, alignment: .topLeading)`，卡片高度严格跟内容走，四边保持一致 contentPadding。
  - `RGBView` 去掉外层 `.frame(minHeight: geo.size.height, alignment: .top)`。
  - 设置页、状态栏页的 `EqualHeightHStack` 改为 `HStack(alignment: .top, spacing: 10)`，不再强行等高拉空。
- 页头右上角胶囊统一：
  - `Chip` 增加可选 `dot`（5.5pt 圆点 + 同款胶囊），所有页头状态统一使用 Chip 尺寸/字重/圆角（10.5 semibold，h8/v3，0.8 描边）。
  - `LiveBadge`（概览/性能）按同款胶囊尺寸收紧（dot 12 + 10.5 semibold，h8/v3）。
  - 灯光页 `badge()` 改为 `Chip(dot: true)`；驱动页补上 `X/X 已安装 + N 项可更新` 状态胶囊；体检页补上总状态胶囊（全部通过/失败/体检中）并保留原操作按钮。
- 验证：typecheck 通过，`zsh build-swift.sh` BUILD_EXIT=0，DMG 校验通过；1020×732 窄窗逐页截图确认卡片底部留白 12pt、页头胶囊高度与风格一致。

## 2.23 build26/27（2026-12-18）行内等高恢复 + 页头胶囊按概览页统一
- 行内等高恢复：
  - `Card` 恢复 `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)`，在 EqualHeightHStack / RGBRowLayout / Grid 中吃满行高，同一行底边齐平；普通 ScrollView 仍按内容自然高度。
  - 设置页两行、状态栏内存盘/网速行恢复 `EqualHeightHStack(spacing: 10)`；体检 NativeVT/NVDEC 行改用 `EqualHeightHStack(spacing: 10)`；灯光行 `RGBRowLayout` 右列也提案行高，左右列底边对齐。
  - 等高卡片内部避免底部大空白：设置版本卡在 logo 块后加 Spacer，把硬件后端/机型两格压到卡片底部 12pt；灯光键盘卡在调色板前加 Spacer，让颜色/应用区贴底。
  - 状态栏「内存与硬盘」去掉“内存/硬盘”小标题，内存项改为「内存占用率」，与「网速」同为 3 个磁贴，左右卡自然等高，无底部空白。
- 页头右上角胶囊：
  - 新增 `StatusPill`，完全沿用概览页 `LiveBadge` 的胶囊外观（圆点环 12/5.5、10.5 semibold、h8/v3、4% 底 + 10% 描边 0.8）。
  - 状态栏「已启用 N 项」、设备控制散热/功耗/基准、灯光键盘/海岸灯、设置 Build 改用 `StatusPill`。
  - 体检中心与驱动组件页不强制加胶囊：移除 build25 新增的 status chip，体检保留原导出/开始体检按钮，驱动页头恢复无 trailing。
  - 设备控制副标题缩短为「连续互通相机 / 显卡路由 / 散热 / 功耗 / 充电阈值 · 硬件真实回读」，避免两个胶囊挤压截断。
- 验证：typecheck 通过，build26/build27 BUILD_EXIT=0，DMG 校验通过；1020×732 窄窗逐页截图确认行内等高、卡片底部留白与胶囊样式一致。

## 2.24 build28（2026-12-18）移除冗余总览卡 + 侧栏底部状态去底板
- 灯光矩阵页去掉顶部「灯光总览」卡，直接进入「键盘灯效 / 海岸灯 / AP 心跳」行，整页在 1020×732 一屏内更紧凑。
- 驱动组件页去掉顶部「环境总览」卡，直接从「驱动」编组开始。
- 侧边栏左下角「核心服务 · 运行正常」去掉独立圆角底板、渐变描边和阴影，直接融入侧栏背景；保留状态灯、文字与退出按钮自身样式。
- 验证：typecheck 通过，build28 BUILD_EXIT=0，DMG 校验通过；截图确认。

## 2.25 build29 — 代码精简第一批（死代码清理 + 磁贴/胶囊/圆角收敛）

用户要求「优化精简代码，统一分析」，并批准第 1 步（删零引用）与第 2 步（组件收敛）一起做。

### 删除的死代码（全仓 grep 确认仅剩声明，共 16 处 + 派生 4 处）
| 文件 | 符号 |
| --- | --- |
| Widgets.swift | `SkyMetricPill`、`SkySparkPanelModifier` + `skySparkPanel()`、`KPICard`、`FieldGrid`、`TightRow` |
| SkyMSUIStyle.swift | `SkyMSLookMenuLabel`、`SkyMSSectionLabel` |
| CapabilityMiscView.swift | `MenuBarIconStylePicker` |
| MonitorStore.swift | `dgpuSamples`、`dgpuWindow`、`dgpuVramText` |
| MonitorView.swift | `dgpuFullName`、`enum Rhy`（含 blockA/blockB） |
| DriversView.swift | `driverOverviewCard`、`componentState` |
| HealthCheckView.swift | `stateText` |
| RGBView.swift | `lightingOverviewCard`、`lightingMetricTile`（上卡删除后失去唯一调用点） |

另清掉 `Chip.dot` 参数（build25 加的，现无调用）与 `aboutCard` 里未使用的 `let os`。
总行数 29266 → 28925（-341）。

### 新增统一基元（Widgets.swift）
- `PillShell` / `.pillShell(h:v:)`：胶囊外壳（8/3 内距 + 4% 底 + 10% 描边），`StatusPill` 与 `LiveBadge` 改为共用，外观与概览页右上角胶囊完全一致。
- `enum Tile`：`radius = 10`（磁贴）、`panelRadius = 12`（卡片内大面板）、`innerRadius = 8`、`padH = 10`、`padV = 8`。
- `TileShell` / `.tileShell(radius:h:v:)`：全宽左对齐 + 统一内距 + 二级面板，一行替代原来每个磁贴重复 4 行。
- `IconGlyph`：26pt 圆角图标块（常态 0.16 着色 / 选中与开启 0.20 / 关闭 6% 中性灰 + 灰图标 / `stroked` 细描边），替代 8 处各写一遍的 ZStack。

### 磁贴收敛（10 → 全部走基元）
`aboutInfoTile`、`appearanceTile`、`modeTile`、`controlSwitchTile`、体检 `wirelessStatTile`、`rateTile`、`rgbControlTile`、`rgbChoiceTile` 全部改用 `IconGlyph` + `.tileShell()`；`lightingMetricTile` 直接删除。
- 图标块尺寸统一 26pt（原来 24/26/28 三种），选中/关闭着色统一 0.20 / 0.06。
- 内距统一 `padH 10 / padV 8`（个别密集列表 9/7、8/6 显式传参）。
- 圆角收敛为两档：所有 `skyMSInnerPanel(radius:)` 的 6/9/10/11 → `Tile.radius`，12/13 → `Tile.panelRadius`（21 处）。
- 顺手修掉一批「面板圆角与描边圆角不一致」的错配（如设置页 appearanceTile 面板 10 / 描边 11，体检无线磁贴 面板 11 / 描边 12），现在 overlay/contentShape 一律跟面板同令牌。

### 验证
`swiftc -typecheck` 通过（仅剩 2 条历史 warning：`item.view` deprecated、`MenuBarMonitors` 已知项）。

## 2.26 build30/31 — 文件拆分 + 切页性能专项

### 第 3 步：Theme.swift 拆分（纯搬家，零逻辑改动）
1239 行拆成四个文件，编译产物类型不变：

| 文件 | 行数 | 内容 |
| --- | --- | --- |
| Theme.swift | 597 | 隐藏卡内小字的全局开关、Theme 颜色、Color/NSColor 扩展、AppAppearance、SkyCardGlyph、Card、KVRow、SegmentedPicker、SecondaryButton、kext 门控 |
| Surface.swift | 486 | BackdropBlur、PageBackgroundModifier、GlassWindowStyle、玻璃底座（GlassVibrancyView / OcclusionAwareVibrancy）、SurfaceFilmTone、SidebarBackgroundModifier、GlassCardSurface、SidebarGlassPanelModifier、SidebarSystemChromeClearer |
| PageHeader.swift | 115 | PageHeader 组件 + 「页头搬进系统真标题栏」（pageToolbarHeader） |
| Layout.swift | 88 | EqualHeightHStack（行内等高）、RGBRowLayout（灯光页左右分栏） |

拆分脚本按「顶层声明 + 大括号配平 + 上方注释归属」切分，拆完 `swiftc -typecheck` 干净通过；新文件各补 `import SwiftUI / AppKit`。

### 第 4 步：切页性能
1. **页面级滚动容器 VStack → LazyVStack**（8 页：概览 / 性能 / 灯光 / 体检 / 驱动 / 控制 / 状态栏 / 设置）。以前每页一打开就把十几张卡的整棵视图树全建一遍，现在只建视口内的卡，滚动时增量补齐。
2. **驱动页进页读盘移出主线程**：`DriversView.refresh()` 里 4 次 `stateFromCache()`（stat 各组件 Info.plist + 读发布缓存）改到 `Task.detached` 批量读，读完回主线程一次性赋值；与体检中心的 `refreshDriverComponents()` 同一套做法。之前点「驱动组件」第一帧会卡一下就是这四下同步读盘。
3. **切页耗时探针**（`SwitchTrace`，默认零开销）：`SKYCC_TRACE_SWITCH=1` 启动时把 `click → appear`（视图树构建）与 `appear → first-frame`（首次布局+绘制）写入 `/tmp/skycc_switch.log`。
   - 已知限制：`begin()` 目前只挂在 `RootView.route(to:)`（跨页跳转 / 控制页「去灯效页」）；**侧栏点击走的是 `SidebarPanel` 直接改 binding，不经过 route**，所以侧栏切页目前采不到点。下一轮把 begin 挪进 SidebarPanel 的点击动作里即可（不能挂 `onChange(of: page)`，那会让 RootView.body 重新依赖 page，正是之前优化掉的全量重建）。
   - 本轮实测未取到数字：尝试用 `launchctl setenv` 注入环境变量启动，日志为空，确认是上面这条原因，不是环境变量没进去。

### build31 视觉验收
8 页逐页截图确认 LazyVStack 无回归：卡片间距、行内等高、页头胶囊、卡内磁贴全部与 build29 一致；驱动页异步刷新后「已安装 / 最新」版本号照常显示（3.4.4 / 2.5.20 / 1.0.3 / b12921），没有闪空。

## 2.27 build32 — 第 3 步收尾：超长视图体拆分

纯结构拆分（把大段视图体搬成同文件的私有 `@ViewBuilder` 属性/子视图），零行为、零外观改动：

| 文件 | 拆分内容 |
| --- | --- |
| MonitorView.swift | `cpuCard` → `cpuUtilRow` / `cpuThreadGrid` / `cpuCoreTempGrid`；`gpuCard` → `gpuUtilRow` / `gpuPanels` / `gpuFooter` |
| RGBView.swift | `effectCard` → `effectToggleButton` / `effectSpeedBrightRow` / `effectFootNote` / `effectMusicStatus` |
| DriversView.swift | `nvidiaHeroCard` → `nvidiaStatusTrailing` / `nvidiaInstallProgress`；`networkUpdateCard` → `networkStatusTrailing` / `networkInstallProgress` |
| SystemTweakCard.swift | `body` 的 Card 内容 → `tweakBody`（body 只剩外壳 + onAppear / task / onReceive 生命周期回调） |

踩坑记录（下一轮别再犯）：
- `DriversView.swift` 拆分 `nvidiaHeroCard` 时用「按字符串 index 撞结束位置」的脚本切歪了一次（重复块 + 截断 + `nvidiaStatusTrailing` 少闭合），最后从 `/tmp/skycc_sources_backup_1940/SkyCC/DriversView.swift` 还原，重放 build29 的删除与半径令牌、build31 的 LazyVStack 与异步 refresh，再用「按行 + 大括号配平」重拆。
- 教训：① 不能用「`s.index(anchor)`」从全文找结束锚点（可能命中的是排在前面的同名块）；② 闭包起始行 `}) {` 自身 `{`/`}` 抵消，配平起点要从下一行 `depth = 1` 开始算；③ 拆完必做 `swiftc -typecheck` 再动下一个。

未拆（收益低、留观）：`CapabilityMiscView.generalCard`（109 行，多为行内副视图）、`MonitorView.memCard`（91）、`RGBView.keymapSection`（89）、`ControlView.fanManualCard`（87）、`ContinuityCameraCard.body` / `GpuRouteCard.body`。

### 验证
`swiftc -typecheck` 0 error；`build-swift.sh` → BUILD_EXIT=0，DMG 校验通过；驱动页 / 设置页截图与 build31 一致（驱动页版本号 3.4.4 / 2.5.20 / 1.0.3 / b12921 正常，设置页外观磁贴、系统调整各行正常）。

## 2.28 build33 — 驱动页改版（方案 A：分组列表）

用户反馈驱动页「不咋好看」，确认走分组列表方案 A（2026-12-19）。只改排版形式，不改功能与卡片底板：

- **每段一张玻璃卡**：整页只两张 `DriverGroupCard`（驱动 2 行：NVIDIA / 网卡；组件 3 行：userland / llama / pytorch），底板直接用 `Card` 同一套 `GlassCardSurface`（圆角 22），行间 `DriverRowDivider` 内缩细线（从标题文字起点 60pt 开始）。5 项一屏看完（原要两屏多）。
- **行结构 `DriverRowView`**：原品牌图标（NVIDIA 绿眼 / wifi / cuda 组件各自 logo，无改动）｜ 名称 13pt semibold + 一行说明（`entrySub`）｜ 等宽版本列「已装 → 最新」右对齐 148pt（一致绿 / 有更新琥珀 / 未装灰）｜「更新说明」胶囊（`SkyMSLookCompactButtonStyle`，点开在本行下方内联 `ReleaseNotesBlock`，不再常驻占一行）｜ 操作区 ｜「⋯」菜单（`Menu` + `.borderlessButton`，自绘 22×20 同标题栏图标钮，内含：检查更新 / 重新安装 / 卸载…）。
- **主次分明**：只有「可更新 / 未安装」的行出主按钮 `SkyMSLookPrimaryButtonStyle`（文案「更新到 x」/「安装驱动 x」/「立即安装」/「重试」/ 忙时 shortLabel）；其余行是 `StatusPill`（已是最新绿 / 检查失败红 / 未检查·未安装灰 / 卸载后琥珀）；`.checking` 时显示 mini 转圈 + 「检查中…」。
- **页头右上角**：新增全量刷新圆钮（`SkyMSLookHeaderButtonStyle`，`checkAllNow()` 五项各查各的）+ `StatusPill`（`N 项可更新` 蓝 / `全部最新` 绿，dot:true），对齐概览页胶囊。
- **细节**：行 hover 浅底高亮；进度条 / 日志 / 失败信息全部内联在行下方（`detail`），不顶高整行；删除已无用的 `overviewItems` / `DriverOverviewItem`（环境总览移除后的残留）、`versionBlock`、`identityLine`、`nvidiaButtons` / `networkButtons` / `componentButtons` / `nvidiaStatusTrailing` / `networkStatusTrailing` 等旧卡壳。
- 之前拆出的 `nvidiaInstallProgress` / `networkInstallProgress` 沿用，仅改为行内联布局（左右 14、下 11 内距）。

### 验证
`swiftc -typecheck` 0 error；`build-swift.sh` → BUILD_EXIT=0，DMG 校验通过；实机截图：5 行一屏、页头「1 项可更新」、userland 行蓝色主按钮「更新到 1.0.2」（`SkyMSLookPrimaryButtonStyle`）、NVIDIA 行点「更新说明」内联展开正常。

## 2.29 build34 — 修复：组件有更新时侧边栏不亮「有更新」

2026-12-19 用户反馈：驱动组件有更新（userland 1.0.3 → 1.0.2）但侧边栏「驱动组件」没「有更新」胶囊。
根因：12-13 三独立组件（userland / llama / pytorch）拆出来后没接进 `UpdateBadgeCenter`（`.drivers` 只取 `nvidia || network`），
`checkComponentNow()` 也不通知徽标中心，每日静默检查也只查驱动不查组件。

- `UpdateBadges.swift`：新增 `componentsHaveUpdate` + `refreshComponents()`（三组件任一 `.available` 即亮，未装/未查不亮）；
  `hasUpdate(.drivers)` 改为 `nvidia || network || components`；`refreshFromCache()` 加 `refreshComponents()`；
  `runNetworkChecks()` 补三个 `ComponentReleaseStore.fetchLatest`（共用失败标记，24h 节流 / 失败 2h 重试）。
- `DriversView.swift`：`checkComponentNow()` 完成回调刷 `refreshComponents()`；驱动/网卡/三组件安装成功 `onChange` 里同步刷新对应徽标。
- 验证：build34 `BUILD_EXIT=0`；启动后概览页截图侧边栏「驱动组件」已显示琥珀色「有更新」胶囊（当前 userland 有更新）。

## 2.30 build35 — 性能专项（A/B/C/D）：@Observable 细粒度 + 清主线程阻塞 + 合并切页事务

用户反馈改版后「切换标签页还是有点卡」。`top`/`sample` 实测：静置 idle CPU 约 9~13%，热点在 SwiftUI AttributeGraph 刷 body + AppKit 重排。四项一起落地：

- **A. MonitorStore：ObservableObject → @Observable（Observation 逐属性追踪）**
  - 删掉全部 `@Published`；任意字段赋值不再 objectWillChange 广播全页——只让真正读了该属性的视图 body 重算。
  - 全部视图从 `@EnvironmentObject var store: MonitorStore` 统一改成 `@Environment(MonitorStore.self) var store`；`SkyCCApp` 用 `@State private var store = MonitorStore.shared` + `.environment(store)`；`MenuBarExtra` 同上；`MenuBarLabel` 上多余的 store 注入删除（它只订阅 ConnectionFlag）。
  - `AboutWindow` / `MenuBarStatusView` 的 `@ObservedObject private var store` → `private let store = MonitorStore.shared`（Observation 照常追踪 body 内读取）。
  - `LiveBadge` 改成自己从环境读 `connected/updatedAt/snapshotMs`（不再由页面 body 传参读值）；概览 `LiveBadge()`、性能 `LiveBadge()`。每拍 updatedAt/snapshotMs 变化只重算这颗胶囊，不再牵动整页。
- **B. 静态页去整对象订阅**：随 A 自动解决——灯效/控制/设置/体检/全数据/状态栏只追踪自己读到的属性。
- **C. 清主线程同步阻塞**
  - 驱动页 `DriversView`：`nvidiaState/nvidiaRelease` 初始值改为静态快照（`lastNvidiaState/lastNvidiaRelease` 只读一次缓存），`refresh()` 把 NVIDIA/网卡/三组件共 6 项 `stateFromCache` 全部挪进一个 `Task.detached` 一次读完再回主线程回填；`refreshNvidia/refreshNetwork/refreshComponent` 全部后台化；检查/安装/卸载成功回调都改走这三个 helper（不再在主线程 `stateFromCache`）。
  - `NvidiaUpdate.installedVersion()` 第 3 步兜底不再主动起 `kmutil showloaded`（只用已有 `_kextListCache`）——之前未装驱动/无缓存时点驱动页会在主线程同步跑 `kmutil`（本机 0.4s+）。`components()`/`kextList` 仍由体检中心后台任务按需触发。
- **D. 切页与侧栏动画**
  - `RootView.route(to:)`：合并两拍事务（原来先 `page` 再下一拍 `detailPage`，一次点击两轮 SwiftUI 更新 + 两轮布局）→ 同一事务里一起改，SwiftUI 合并为一次更新。
  - `SidebarPanel.navRow`：`.animation(.easeInOut)` 从整行收窄到选中胶囊底色（0.12s），不再把整行字重/图标/阴影拉进动画事务。

### 验证
`swiftc -typecheck` 0 error；`build-swift.sh` → BUILD_EXIT=0，DMG 校验通过（build35）。实机：各页切页渲染正常（概览/性能/体检/状态栏/控制/灯效/驱动/设置），驱动页版本/更新状态回填无闪动；`top` 静置 CPU：概览页 ~2%（原 9~13%）、设置页 ~0%（原 9~13%）。

## 2.31 build36 — 修正：GPU 卡片引擎面板底部留白 / 两列未对齐

用户截图反馈性能页 GPU 卡「GR 3D / FB·Copy / ENC / DEC」左侧面板底部空一截，与右侧遥测面板（核心频率…JPEG 引擎）不对齐。

- 根因：左列原来用 `LazyVGrid` 2×2，行高按内容算（引擎格=标签+进度条比右侧遥测格矮 ~4pt/行），外框又固定 78 高 + `.top` 对齐，剩余高度全堆在底部。
- `MonitorView.gpuPanels`：左列改为 `VStack(spacing: 8)` 包两行 `HStack(spacing: 14)`，每行 `.frame(maxHeight: .infinity)` 平分高度；`engineCell` 内部加 `Spacer(minLength: 0)` 把 `MiniBar` 压到行底并 `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)`。
- 效果：两列第 1 行标签、第 2 行标签、第 2 行底部逐行齐平，左列底部不再留空带；面板高度仍 78、卡片高度不变。

### 验证
`swiftc -typecheck` 0 error；build36 `BUILD_EXIT=0`，DMG 校验通过；实机性能页截图：GPU 面板左右两列上下行对齐，进度条贴行底。

## 2.32 build37 / build38 — 修正：灯光页展开灯效时整列被拉高 + 滚动条吃掉右边距

用户反馈两处：① 灯光页「键盘灯效」点展开后所有卡片一起被拉高；② 本来没滚动条，展开后滚动条出现把右侧间距吃掉。

- **展开拉伸（build37，Layout.swift）**：`RGBRowLayout.placeSubviews` 原来把 `max(leftH, rightH)` 同时提给左右两列，左列展开变高后右列（海岸灯 / AP 心跳）也被按这个高度摆放，Card 内尾部 Spacer 把两张卡一起撑开。改为两列各按自己的自然高度摆放（`sizeThatFits(width:, height: nil)`），容器总高仍取两者最大值。
- **滚动条（build38，全部页面 ScrollView + 侧栏）**：实测本机 macOS 26 上 `.scrollIndicators(.hidden)` 仍会画原生 NSScroller（最小 SwiftUI 复现确认），`.scrollIndicators(.never)` 才彻底不画。9 个页面主 ScrollView（概览/性能/体检/状态栏/控制/灯光/驱动/设置/全数据）与侧栏统一改为 `.scrollIndicators(.never)`，滚轮/触控板滚动不受影响。展开灯效后不再出现滚动条，内容宽度与右侧 16pt 边距恒定（截图像素扫描：卡片右边界 x=1002/1004、边距区亮度 52 与收起态一致）。

### 验证
`swiftc -typecheck` 0 error；build37/38 均 `BUILD_EXIT=0`，DMG 校验通过；实机灯光页：展开 15 种灯效后右侧海岸灯 / AP 心跳保持自然高度、整页无滚动条、右边距一致；设置页同样无滚动条。

## 2.33 build39 — 灯光页收起对齐 + 安装器三件套 Next 视觉重做

- **灯光页收起态底边对齐（Layout.swift / RGBView.swift）**：`RGBRowLayout` 新增 `alignBottoms` 参数，`RGBView` 传 `alignBottoms: !effectsExpanded`；收起时左列「键盘灯效」与右列「AP 心跳」底边像素齐平，展开 15 种灯效时右列保持自然高度、不拉高、不出现滚动条。
- **自研安装器 app（Sources/InstallerApp/InstallerApp.swift）**：整页重写为 Next 深色玻璃风（背景晕染、skyCard 圆角 18、渐变主按钮、header 应用图标 62pt + 版本/机型胶囊 + 状态胶囊、idle 四宫格 + 本次更新卡、installing 进度卡 6 步 + 日志卡、done/failed 页）。build39 已编译进 DMG，首屏实机验证正常。
- **DMG 重设计（Tools/make_dmg_assets.swift、build-swift.sh 第 8 段）**：新增 660×420 背景生成器（深冷色底 + 蓝紫晕染 + 淡点阵 + 顶部字标 + 机型副标 + 底部胶囊提示 + 两块浅色名牌底板）；Finder 排版固定卷名 `Sky CC 安装器`、图标 104、POSIX alias 背景；「Sky CC 安装器」/「卸载 Sky CC」名牌与 Finder 标签横纵居中（像素回测：白底 118×22 / 103×22，文字边距 L/R≈21~23、T/B=5/6）。
  - 踩坑：macOS 26 Finder 图标视图 `background picture` 只认 PNG（TIFF 不显示）；必须用 POSIX alias 而非 HFS 冒号路径；Finder 深色 DMG 中标签文字为黑色，需垫浅色名牌底板；`set position` 返回值含 +13 网格偏移，标签以图标视觉中心为轴居中对齐。
- **卸载脚本包成 App（Tools/make_uninstall_icon.swift、templates/UninstallApp/）**：`卸载 Sky CC.app` Icon 为红橙渐变圆角方块 + 纯 NSBezierPath 手绘白色垃圾桶（inset=196，主体占比 0.616），launcher 在新 Terminal 运行原 `uninstall.command`。用户确认仅缩小卸载 App、不动安装器；本机系统图标缓存导致旧路径仍显大图标（文件本身已缩小）。
- **pkg 外壳重做（Tools/make_installer_assets.swift）**：背景改 Next 冷色调 + 晕染 + 点阵 + 横版品牌标；welcome/conclusion/license 三页改为 Installer HTML 视图可用的极简排版（仅字体/颜色/表格/圆点列表，无 CSS 变量/flex/背景盒/圆角），紧凑无滚动条，`__VERSION__` 注入版本；重新套壳产出正式 `Sky CC-3.3.4-LAPQC71x.pkg`。踩坑：macOS Installer 的 HTML 视图不支持 CSS 变量、flex、box 背景/圆角、渐变字，会渲染成白方块/竖向蓝条/选中高亮条。

## 2.34 4.0.0 — 源码/产物逻辑审计与正式发版

2026-12-19 用户要求：检查 SkyCC 源码与产物逻辑 bug，然后升 4.0.0。先写 `CHANGELOG.md` 4.0.0 段，再构建，保证安装器 ReleaseNotes 抓取正确。

### 逻辑 bug 修复

1. **安装器步骤进度卡在 0 / 标题截断**（`Sources/InstallerApp/InstallerApp.swift`）：轮询解析 `STEP n/6 标题` 时误对 `"1/6"` 做 `Int(...)`，永远 nil，导致 `phase.stepIndex` 一直为 0、进度条/步骤高亮不推进；同时标题解析取 `parts[2]` 会把带空格的步骤名（如「安装主程序到 /Applications」）截成只剩 `/Applications`。改为按 `/` 拆分取 n，标题用 `parts.dropFirst().joined(separator: " ")`，并在当前运行完整日志（最多 300 行）中取最后一个 STEP；界面日志尾部由 14 行放宽到 60 行，避免长步骤输出把 STEP 行滚出解析窗口。
2. **组件 semver 误报更新**（`Sources/SkyCC/ComponentUpdate.swift`）：`isNewer` 对非 b/纯数字版本直接 `latest != installed`，本机版本较新（如本机 2.8.1 / 远端 2.8.0）也会亮更新。改为逐段数字比较（缺段补 0，自动去前缀 v）；构建号 bN / 纯数字保持原逻辑。另 `fetchLatest` 成功但无匹配 release 时清理本地 release 缓存，避免残留旧版更新徽标。
3. **更新检查并发写竞争**（`Sources/SkyCC/UpdateBadges.swift`）：5 路异步检查回调并发写 `failed`；改为带锁的 `FailureFlag`，汇总时读取。
4. **隐藏窗口时断连状态不更新**（`Sources/SkyCC/MonitorStore.swift`）：`refresh` 失败只剩 `windowVisible` 为真才置离线，菜单栏 S 飘带会保留假在线；改为无论窗口可见与否都同步 `connected` / `ConnectionFlag`。
5. **CUDA 体检 L4 超时被覆盖**（`Sources/SkyCC/HealthCheckEngine.swift`）：`rmmsgctl GET` 超时先置 `.fail`，末尾又按 NVRM 版本覆盖为 `.pass`；改为记录 `l4Failed` 优先判失败。

### 4.0.0 构建与产物验证

- `build-swift.sh` VERSION / `BuildVersion.swift` / `latest.json` 全部升至 `4.0.0`，CHANGELOG 4.0.0 段置顶（ReleaseNotes 注入 19 行，实机 DMG 内已核对）。
- `zsh build-swift.sh` → 退出码 0：主程序第 1 次编译通过（仅保留 MenuBarMonitors `item.view` 废弃警告，注释已说明为自适应宽度所需）；pkg / DMG 校验通过。
- 产物：`Sky CC-4.0.0-LAPQC71x.dmg`（10797679 bytes，sha256 `e4b032...81d6`）、`Sky CC-4.0.0-LAPQC71x.pkg`（sha256 `17f634...f464`）。
- 产物复查：DMG 安装器 `CFBundleShortVersionString/CFBundleVersion=4.0.0`，内嵌 Sky CC.app=4.0.0 且 `codesign --verify --deep --strict` 通过，卸载 App=4.0.0；pkg Distribution version=4.0.0、welcome 含 4.0.0、载荷 `Applications/Sky CC.app`=4.0.0。
- `latest.json` 指向 `4.0.0` Gitee 下载地址，`size`/`sha256` 与实际 DMG 字节一致。
