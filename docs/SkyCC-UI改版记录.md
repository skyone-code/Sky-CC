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