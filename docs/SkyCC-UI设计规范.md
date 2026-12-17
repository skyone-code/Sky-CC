# SkyCC / SkyMS 通用 UI 设计规范

- 版本：2026-12-18（卡片设计定稿：概览页 / 性能监测页）
- 适用范围：SkyCC、SkyMS 及后续同一视觉语言的 macOS SwiftUI 应用
- 参考实现：SkyCC `Sources/SkyCC/Theme.swift`、`Widgets.swift`、`SkyMSUIStyle.swift`、`SkyPalettePicker.swift`

## 1. 视觉语言

- 基底：macOS 原生窗口与侧边栏结构，不破坏系统标题栏、导航和滚动手感。
- 强调色：蓝 → 蓝紫渐变；所有主要操作、选中态、开启态统一使用。
- 形态：圆角卡片 + 轻描边 + 柔和阴影；卡片内部禁止再套带阴影的卡片。
- 数据可视化：状态条/进度条一律使用“同色系渐变”，不允许亮色直接衰减成背景灰。

## 2. 设计 Token

### 2.1 品牌色

| Token | 值 | 用途 |
| --- | --- | --- |
| `accent` | `rgb(0.31, 0.54, 1.0)` | 主强调色、图标、强调描边 |
| `accentAlt` | `rgb(0.52, 0.38, 1.0)` | 渐变终点 |
| `tileGradient` | `rgb(0.34, 0.63, 1.0) → rgb(0.55, 0.40, 1.0)` | 页头 44×44 图标块、磁贴 |
| `accentGradient` | `accent → accentAlt`，topLeading → bottomTrailing | 主按钮、开启态开关、选中分段、卡片标题竖条 |

### 2.2 同色系渐变

实现：`Color.skyHueGradient(startPoint:endPoint:)`（`Theme.swift`）。

- 转到 sRGB/HSB 后保持色相 `h` 不变。
- 亮端：饱和度 `max(0.18, s * 0.78)`，明度 `min(1, b * 1.06 + 0.08)`。
- 深端：饱和度 `min(1, s * 1.06 + 0.04)`，明度 `max(0.32, b * 0.86)`。
- 中性色（`s < 0.06`）：保持无彩色，仅做明暗层次。
- 应用位置：`MiniBar(gradient: true)`、`StackedBar` 每段、`Chip(filled: true)`、电池液柱、风扇负载条、存储容量条、版本胶囊渐变态。
- 禁止：用 `color → color.opacity(0.5)` 直接做状态条渐变。

### 2.3 圆角与间距

| 层级 | 圆角 | 说明 |
| --- | --- | --- |
| 大卡片 | 18 continuous | `Card`、`GlassCardSurface` |
| 内嵌面板 | 10 continuous | `skyMSInnerPanel` |
| 主/次按钮 | 7 continuous | 高度 24 |
| 紧凑按钮/图标按钮/调色块 | 6 continuous | 高 20–22 |
| 分段控件外框 | 10（compact 9） | 内段 8 |

- 卡片默认内边距 18；性能监测页卡片通过 `Card(contentPadding: 16)` 统一 16。
- 卡片内容块间距：概览页 10，性能页 8；同排卡片通过 `gridEqual()` + `Card` 自身 `maxHeight: .infinity` 撑满行高。
- 内嵌面板：底色 `Color.primary.opacity(0.025)`，描边 `Color.primary.opacity(0.06)` 0.7pt，圆角 12 continuous，无阴影。
- 卡片标题栏 spacing 9，标题栏与内容间距 13。

## 3. 卡片规范

### 3.1 标准卡片 `Card`

- 圆角 18，默认内边距 18，可传 `contentPadding` 覆盖（性能页统一 16）。
- 根视图 `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)`，配合 `gridEqual()` 让同排卡片等高并撑满背景；内部由弹性曲线区吸收高度差，底部内容框保持统一边距。
- 标题栏：
  - 左侧 28×28 圆角图标块（`SkyCardGlyph` 按标题取图标与色相；无匹配时退回 3×16 渐变竖条）。
  - 标题 14.5pt semibold，`styledLabel` 规则：含小写字母原样显示（保护 dGPU / iGPU），否则 uppercased。
  - 可选 `badge` 紧跟标题（如型号、`EC 风扇控制`、`内置锂电池`）；可选 `trailing` 靠右（Chip）。
- 底部规则：每张卡片最底部内容框距卡片外沿保持统一（性能页 16pt 内边距）；`Card` 尾部不再放 `Spacer`，避免 VStack spacing 额外叠加 13pt 底部空白。

### 3.2 卡片表面

普通路径（`GlassCardSurface`）：

- 普通路径与侧边栏同一套透明逻辑：只用很轻的 `skin.bgColor` 覆盖层 + 0.8pt 轻描边，不叠加多层渐变与投影；自定义背景图 / 默认模糊半透底都能像侧栏一样透出来：
  - Dark：`skin.bgColor` 不透明度 0.22，描边 white 0.14。
  - Light：`skin.bgColor` 不透明度 0.26，描边 white 0.66。

玻璃路径（macOS 26+ 且玻璃皮肤开启）：`glassEffect(.clear, in: shape)`，不再叠普通蒙色。

### 3.3 卡片内分组

- 二级分组标题：`SkyMSSectionLabel`，11pt semibold，`Theme.dim`；附注 10.5pt `Theme.dim2`。
- 数据对照区：优先无底板，用留白和分隔线区分；需要成组时使用统一 `panelBg`（2.5% 底 + 6% 描边 + 圆角 12）。
- 同一行多指标（遥测）：窄宽度优先减间距、压缩字号，不要隐藏标签。

### 3.4 概览页卡片（定稿）

- **Hero 条**：始终单行。68×54 原图电脑图标（无底板）+ 16pt bold 机型名 + 三枚 9.5pt 紧凑 Chip；右侧 4 个紧凑统计块（运行时间 / 进程 / 热压 / 电源），独立淡底描边圆角 9，最小宽 60，统计块整体 `fixedSize`，名称列弹性收缩，最小窗口不换行。
- **设备 / 系统 双列身份卡**：扁平 5 行，无内嵌面板、无 2×2 小块。每行 `SkyInfoRow`：28×28 图标块 + 11.5pt 标签 + 右侧 12.5pt semibold 数值 + 9.5pt 副值，行距上下 10，行间 `SkyCardDivider`。
  - 设备卡：处理器、图形（短型号，如 `UHD 630 + RTX 2070 Super Max-Q`）、内存、启动卷、显示器。
  - 系统卡：系统版本、构建版本、序列号、启动时间、系统状态；不再重复显示 `MacBookPro16,1`。
- **存储卡**：去掉下载/上传速度（存储不是网速）。每个卷：22×24 图标块 + 挂载点 + 设备胶囊 + 文件系统胶囊 + 已用/总量 + 百分比，下方 6pt 同色渐变容量条。SMART 区标题 `硬盘健康 NVMe SMART · N 块盘`；最多两块盘时并排一行并用竖线分隔，只有一块盘时占满整行；每块盘显示状态勾、型号、已用寿命/可用备件、温度（悬浮显示累计读写）。
- 卡片底部边距统一 18（18pt 内边距 + 1pt 边框 = 19）。

### 3.5 性能监测页卡片（定稿）

两列三行：CPU / GPU、内存 / 网络、风扇 / 电池。全部 `contentPadding: 16`，曲线区使用 `sparkBox`（淡底描边圆角 10 + 左上角 8pt 轴说明）并以 `maxHeight: .infinity` 吸收行高差。

- **CPU 卡**：标题 badge 为 `型号 @ 实时频率`，右侧 Chip `6 核 / 12 线程`；主行 32pt 使用率（禁止换行）+ “CPU 使用率 / 实时 · 负载 1/5/15 分钟” + 温度/功耗两枚 `metricPill`（频率胶囊去掉）；曲线；`线程负载 12 逻辑线程` 标题行（右侧最高/最低）+ 4×3 线程网格（`T0–T11`，5pt 渐变条、数值右对齐，内边距 10、行距 10）；底部 `C0–C5` 六个并排核心温度胶囊（淡色底 10% + 描边 24% + 着色温度值），用 `ViewThatFits` 自适应：放得下显示 `C0 47℃`，变窄放不下时只显示 `47℃`；无小标题、无条形。
- **GPU 卡**：标题 badge 为完整独显型号 + 降频徽标（bit0 GPU 空闲须滤掉），右侧 Chip `第三方驱动`；主行 GR 利用率 + 温度/功耗 `metricPill`；曲线；中部两块等高面板（无“引擎占用/驱动遥测”小标题）：左侧 2×2 引擎（GR 3D / FB·Copy / ENC / DEC，5pt 条，与线程条同粗细；百分比 `fixedSize` 不换行，键名可缩到 0.55），右侧 3×2 遥测（核心频率、显存频率、P 级 / 功耗墙、显存控制器、JPEG 引擎，字号缩小为 8.5/11）；底部两行 GPU 摘要面板：RTX 行只保留“显存”，Intel 核显行保留“利用率 + 显存”，两列等宽、标签和值在上方贴近排列，下方 4pt 满宽薄条。
- **内存卡**：主行 32pt 百分比 + 已用/系统可见；曲线；10pt 分段条（应用/联动/压缩/交换/其他）；四色图例并排 + 右侧压力状态；底部 4 项等宽面板：应用内存、活跃内存、已压缩、交换使用，项间 1pt 竖线。
- **网络卡**：两块速率面板（24×24 图标块 + 标签 + 15pt 数值/单位）；双曲线（下行青色、上行紫色）；底部只显示一个主接口行（状态点、名称、IP、累计收发）与 `全部 N 个接口 ›` 胶囊按钮，点击用 popover 展示全部非回环接口，不改变卡片高度。
- **风扇卡**：标题 badge `EC 风扇控制`，右侧模式 Chip；去掉最低转速与重复的实时“最高”列；两行全宽风扇行，每行：54pt 圆环（较粗描边 `size*0.095`，内部数值/单位同步缩小）+ 中间 `风扇名 + 27pt RPM`（带 `minimumScaleFactor(0.55)`）+ 右侧分隔线后两列：温度（按温度着色）+ 占空比（15pt）。
- **电池卡**：标题 badge `内置锂电池`，右侧状态 Chip；电池图形直接放在卡片底色上（无背板框），86pt 宽圆角电池 + 5pt 电池帽 + 内部白色百分比，去掉外部“当前电量”文字；右侧 2×2 指标面板（电压 / 电流 / 功率 / 温度）+ 底部三行面板（循环次数 / 电池健康 / 满充容量 Wh，无容量时回退 mAh）。

### 3.6 侧边栏透明度与性能

- macOS 26 上 `NavigationSplitView` 会自动给侧栏套系统 Liquid Glass 容器（`NSContainerConcentricGlassEffectView`）与 `NSBlurryAlleywayView` 背板，默认皮肤下会挡住页面背景且额外吃 GPU。
- `SidebarSystemChromeClearer` 只清理系统附加壳：隐藏 `NSBlurryAlleywayView`，把系统侧栏玻璃容器设为 `.clear` 且取消染色；应用自己的玻璃模式开关与 `sidebarGlassPanel()` 保持不变。
- 默认皮肤保持“模糊半透”观感，侧栏与详情共享同一页面背景；卡片也使用同源透明底，不需要开启玻璃模式。
- `sparkBox` 曲线区顶部预留 13pt 给「XX · 60 秒」标签，曲线不再穿过文字。

### 3.7 性能优化约定

- 卡片底只用单层半透填充 + 单色轻描边，禁止恢复多层渐变 + 大半径阴影。
- 内嵌面板（`skyMSInnerPanel`）用单色淡底 + 单色描边，不用渐变叠层。
- 风扇卡不做每秒转速隐式动画；电池液柱与百分比不加阴影。
- 实时刷新页（性能监测）避免对整窗大范围重绘的高成本图层效果。

## 4. 页面标题与导航

- 侧边栏与页头标题必须完全一致，不允许一个叫“状态栏显示”、另一个叫“状态栏”。
- SkyCC 页面标题固定为：设备概览、性能监测、体检中心、状态栏、设备控制、灯光矩阵、驱动组件、设置。
- 页头结构（`pageToolbarHeader`）：
  - 44×44 圆角 12 渐变图标块 + SF Symbol 19pt semibold 白色。
  - 标题 21pt bold，lineLimit 1；副标题 11.5pt secondary，lineLimit 1。
  - 标题与图标 spacing 13；右侧 trailing 靠右，`fixedSize(horizontal: true)`。
  - macOS 26 使用 `safeAreaBar(edge: .top)`；旧系统使用 `toolbar`。
- 玻璃按钮等标题栏操作：做成纯图标按钮，开启态使用品牌渐变，放在对应卡片标题栏右侧，不单独占一行。

## 5. 控件规范

### 5.1 按钮体系

| 控件 | 高度 | 圆角 | 外观 |
| --- | --- | --- | --- |
| `SkyMSLookPrimaryButtonStyle` | 24 | 7 | 蓝紫渐变、白字 12pt semibold、白描边 0.7、轻投影 |
| `SecondaryButton` | 24（由内边距决定） | 8（历史样式，迁移时统一到 7） | 中性 5.5% 底、8% 描边；支持固定 `width`，宽度加在背景前保证底色撑满 |
| `SkyMSLookMenuLabel` | 24 | 7 | 灰底同款菜单按钮，用于驱动页“重新安装”等 |
| `SkyMSLookHeaderButtonStyle` | 22×20 | 6 | 卡片标题栏图标按钮，与 Chip 同高 |
| `SkyMSLookCompactButtonStyle` | 22 | 6 | 紧凑次级按钮，active 态切蓝紫渐变 |

规则：
- 同一页面主按钮高度必须一致；标题栏刷新按钮与胶囊同高。
- 次按钮需要与下方开关右对齐时，用固定 width（如 SystemTweak 卡 104），不要用 Spacer 硬挤。
- 危险/卸载项保留但置灰，不做成主按钮。

### 5.2 开关与分段

- `SkyMSLookSwitchStyle`：38×20 胶囊，开态蓝紫渐变，关态 `primary.opacity(0.22)`，白色圆形滑块 16pt，内边距 2，0.8pt 描边。
- `SegmentedPicker`：普通高 30，compact 高 24；选中段蓝紫渐变白字，未选中透明；文字单行 `minimumScaleFactor(0.75)`。

### 5.3 Chip

- 非填充：文字 10.5pt semibold monospacedDigit，`color` 前景，12% 底 + 30% 描边。
- 填充：白字，背景 `color.skyHueGradient(.topLeading → .bottomTrailing)`，白色 26% 描边。
- 高度约 20，适合卡片标题栏和温度胶囊。

### 5.4 自定义调色板 `SkyPalettePicker`

- 入口色块：默认 36×22，圆角 6，外描边 18% + 内高光 22%。
- popover 宽 229，内边距 12，标题行 11.5pt semibold；hex 10.5pt monospacedDigit。
- 7 列 × 22×22 色块，间距 7；32 个预设色覆盖彩虹、蓝紫、中性灰阶。
- 选中色块 2pt 强调色描边 + 勾选；浅色块自动用黑色勾选。
- 点击即选中并关闭；替换所有原生 `ColorPicker`。

## 6. 渐变数据条

- 主数据条：`MiniBar` 高 6 圆角 3，背景 `Theme.barBg`；需要层次时 `gradient: true`。
- 堆叠条：`StackedBar` 高 12，段间 1.5，每段独立 `skyHueGradient`。
- 电池液柱、风扇负载条遵循同一渐变函数。
- 语义色（绿/蓝/橙/红）由具体状态决定，但渐变只做同色系明暗变化。

## 7. 响应式与最窄宽度

最小窗口约定：1020×820。

- 横排指标条：使用 `HStack` + 小间距 + `minimumScaleFactor`，标签禁止省略。
- GPU 遥测：3×2 布局（6 项），标签 8.5pt、值 11pt；宽度不足时缩放文字，不隐藏列。
- GPU 底部摘要：名称列 138pt，右侧指标列等宽（`maxWidth: .infinity`）；窄宽度只缩字号不隐藏指标。
- 电池：图形宽 86（外壳列 90），2×2 指标面板 + 三行详情面板随行高拉伸；`100%` 居中白色 15pt bold。
- 风扇：两行全宽面板，54pt 粗描边圆环 + 27pt RPM + 右侧 15pt 温度/占空比；行高随卡片弹性分配，禁止固定 `minHeight` + `Spacer` 制造空白。
- 网络：始终只占一行主接口，完整接口列表放进 popover（宽 350，列表最大高 300 滚动），避免多接口撑高卡片。
- 驱动版本对照：不要内嵌底板；箭头固定在对照中间；`versionBlock` 17pt，不设固定 minWidth。

## 8. 图标与品牌资源

- 图标包结构：
  - `AppIcon/Default`、`AppIcon/Dark`：16/16@2x/32/32@2x/64/128/128@2x/256/256@2x/512/512@2x/1024。
  - `MenuBar/Color`、`White`、`Black`：18px、36@2x、master。
  - `Brand/`：AppIcon-light/dark 1024、`Icon-roundrect-transparent`、`menubar-variants-preview`。
  - `Brand/Wordmark/`：横版/竖版组合、纯字标透明 PNG。
- 应用图标：由 iconset 生成 `AppIcon.icns`，`CFBundleIconFile = AppIcon`。
- 菜单栏：彩色版用于普通状态栏；模板模式使用 Black/White 单色。SkyCC 取 36@2x、逻辑 18。
- 侧边栏 Logo：横版组合透明图按原画布比例缩放（SkyCC 逻辑 146×56；SkyMS 同尺寸 146/292/438 × 56/112/168）。
- 替换图标时保持资源名、Bundle ID、应用名、启动参数不变，避免业务代码改动。

## 9. 反模式清单

- 不要把卡片标题做成小号大写字母而无竖条。
- 不要用透明度衰减代替同色系渐变。
- 不要在卡片内再套带阴影的卡片。
- 不要让较长的 `secondary` 按钮只让文字右对齐而底色仍缩在左边。
- 不要用固定最小高度 + Spacer 撑卡片，容易在窄宽度出现空洞。
- 不要在窄宽度直接隐藏遥测标签；优先缩小字号和间距。
- 不要在一个页面混用原生 `ColorPicker` 与自定义调色板。
- 不要在概览身份卡里恢复内嵌面板 / 2×2 小块，也不要在本机卡重复显示型号 ID。
- 不要在存储卡里显示下载/上传速度；不要把多块 SMART 盘拆成多行。
- 不要在风扇卡恢复温度、最低转速或下方静音行；不要在电池图形后加面板框。
- 不要在性能页 GPU 中部恢复“引擎占用 / 驱动遥测”小标题，或把核心温度改回条形 / 带标题。
- 不要在性能页让曲线区使用固定高度而靠底部 Spacer 撑高，否则底部边距会不一致。