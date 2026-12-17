# SkyCC / SkyMS 通用 UI 设计规范

- 版本：2026-12-18（对应 SkyCC `d9749e5`）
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
| 大卡片 | 16 continuous | `Card`、`GlassCardSurface` |
| 内嵌面板 | 10 continuous | `skyMSInnerPanel` |
| 主/次按钮 | 7 continuous | 高度 24 |
| 紧凑按钮/图标按钮/调色块 | 6 continuous | 高 20–22 |
| 分段控件外框 | 10（compact 9） | 内段 8 |

- 卡片内边距 16；卡片内容块间距 12。
- 内嵌面板：底色 `Color.primary.opacity(0.035)`，描边 `Color.primary.opacity(0.06)` 0.8pt，无阴影。
- 卡片标题栏 spacing 8，标题栏与内容间距 12。

## 3. 卡片规范

### 3.1 标准卡片 `Card`

- 圆角 16，内边距 16，`frame(maxWidth: .infinity, alignment: .leading)`。
- 标题栏：
  - 左侧 3×14 圆角 1.5 的 `accentGradient` 竖条。
  - 标题 13.5pt semibold，`styledLabel` 规则：含小写字母原样显示（保护 dGPU / iGPU），否则 uppercased。
  - 可选 `badge` 紧跟标题；可选 `trailing` 靠右。
- 同排卡片通过尾部 `Spacer(minLength: 0)` 保持等高。

### 3.2 卡片表面

普通路径（`GlassCardSurface`）：

| 外观 | 控制底不透明度（上/下） | 左上高光 | 描边 | 阴影 |
| --- | --- | --- | --- | --- |
| Dark | 0.90 / 0.82 | white 0.045 → 0 | white 0.17 → 0.04，0.8pt | black 0.20，r10，y4 |
| Light | 0.94 / 0.88 | white 0.30 → 0 | white 0.90 → 0.30，0.8pt | black 0.07，r10，y4 |

玻璃路径（macOS 26+ 且玻璃皮肤开启）：`glassEffect(.clear, in: shape)`，不再叠普通蒙色。

### 3.3 卡片内分组

- 二级分组标题：`SkyMSSectionLabel`，11pt semibold，`Theme.dim`；附注 10.5pt `Theme.dim2`。
- 数据对照区：优先无底板，用留白和分隔线区分；仅需要强调边界时使用 `skyMSInnerPanel`。
- 同一行多指标（遥测）：窄宽度优先减间距、压缩字号，不要隐藏标签。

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
- GPU 遥测：6 列，spacing 6，标签 10pt、值 12.5pt；宽度不足时缩放文字，不隐藏列。
- iGPU/dGPU 摘要：用 `GeometryReader` 判断宽度，`< 400` 隐藏型号名，保留显存条/百分比/容量数字。
- 电池：图标宽度 96（宽屏）/86/68（窄屏可递减），电池帽 36/30/22；`100%` 必须同一行，`%` 用白色 12pt。
- 风扇：每个风扇一行横向内嵌面板，左图标+名称+温度胶囊，右大号 RPM+单位；下方渐变条 + 占空/满速说明。禁止固定 `minHeight` + `Spacer` 制造空白。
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