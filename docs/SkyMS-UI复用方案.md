# SkyMS UI 复用方案

- 编写日期：2026-12-18
- SkyCC 参考版本：分支 `ui/skyms-style`，提交 `d9749e5`
- SkyMS 项目：`/Users/skyone/Documents/Sky MS/SkyMS`
- 目标：在不改动 SkyMS 业务逻辑、命令调用、引擎路径的前提下，把 SkyCC 本轮沉淀的 UI 规范、组件和新图标迁移到 SkyMS。

## 1. 现状对照

| 项目 | SkyCC 现状 | SkyMS 现状 | 复用建议 |
| --- | --- | --- | --- |
| 页头 | `pageToolbarHeader`：44×44 图标块 + 21pt 标题 + trailing | `skyMSPageHeader`：同为 44×44 图标块 + 标题/副标题 | 基本一致；补充 macOS 26 `safeAreaBar` 与旧系统分支对齐即可 |
| 强调色/渐变 | `SkyCCMTheme`，`accent/accentAlt/tileGradient` | `SkyMSTheme`，同名同值 | 直接把 SkyCCMTheme 作为共享 token；避免重复定义 |
| 主按钮 | 24 高、圆角 7、描边 + 轻投影 | `SkyMSPrimaryButtonStyle` 内边距较大（约 30+ 高） | 迁入 24 高紧凑版，统一页面按钮密度 |
| 卡片 | `Card(title:)` 统一标题栏与竖条，`GlassCardSurface` 高不透明度 | `skyMSCard()` 旧版 0.70/0.46 半透卡片，无统一标题栏 | 优先替换卡片底色参数，再引入 `Card` 标题栏 |
| 开关 | `SkyMSLookSwitchStyle` 38×20 蓝紫渐变 | 无统一自定义开关，沿用系统/旧控件 | 新增共享开关样式 |
| 调色板 | `SkyPalettePicker` 自定义 7 列色谱 | 无 | SkyMS 若暂不需要配色功能，可先只迁文件不接入 |
| 同色系渐变 | `Color.skyHueGradient` + `MiniBar/StackedBar/Chip` | 暂无；进度条使用纯色/渐变 | 为后续进度/频谱/状态条预留 |
| 图标 | 新图标已替换（`SkyCC-macOS-Icon.zip`） | 本轮已替换为 `SkyMS-macOS-Icon.zip` | 见第 5 节已执行记录 |
| 响应式 | 最小 1020 宽专项适配 | 尚未做类似窄宽度规则 | 按页面逐张卡补充 `minimumScaleFactor` / GeometryReader |

## 2. 可复用文件与组件清单

### 2.1 直接可复用（SkyCC → SkyMS）

来源：`Sky CC UI改版/Sources/SkyCC/`

- `Theme.swift`
  - `Color.skyHueGradient(startPoint:endPoint:)`
  - `GlassCardSurface`（卡片表面参数）
  - `Card` 标题栏模式（3×14 竖条 + 13.5pt semibold）
  - `SecondaryButton`（含 `width` 参数）
  - `SegmentedPicker`
  - `pageToolbarHeader` 的结构与参数
- `SkyMSUIStyle.swift`
  - `SkyCCMTheme` token
  - `SkyCCMPageHeaderIcon`
  - `SkyMSInnerPanelModifier` / `skyMSInnerPanel`
  - `SkyMSSectionLabel`
  - `SkyMSLookPrimaryButtonStyle`
  - `SkyMSLookSecondaryButtonStyle`
  - `SkyMSLookCompactButtonStyle`
  - `SkyMSLookHeaderButtonStyle`
  - `SkyMSLookSwitchStyle`
- `Widgets.swift`
  - `Chip`（同色系渐变）
  - `MiniBar`（`gradient` 参数）
  - `StackedBar`
- `SkyPalettePicker.swift`
  - 自定义 7 列精选色谱 popover
- 图标资源流程（参考 `icons/`、`brand/` 命名）

### 2.2 只参考、不直接复制

- SkyCC 业务 View（概览/性能/体检/驱动/灯效/设备控制）：页面结构、数据模型、后端调用完全不同，只复用卡片和控件规范，不复制视图。
- `SkinCenter` 玻璃皮肤机制：SkyMS 当前采用固定毛玻璃壳层（`SkyMSChrome.swift`），不需要引入 SkyCC 的皮肤切换系统。
- 状态栏菜单、后台服务、体检引擎：与 SkyMS 无关。

## 3. 落地文件规划

建议在 SkyMS `SkyMS/app-src/` 新增/扩展：

1. **`SkyMSDesign.swift`**（扩展）
   - 在 `SkyMSTheme` 增加 `accentGradient/tileGradient`（已有）、统一圆角/间距常量。
   - 补充 `Color.skyHueGradient`。
   - 将 `SkyMSCardModifier` 的不透明度更新为 dark `0.90/0.82`、light `0.94/0.88`，保持圆角 16、描边和阴影参数一致。
2. **`SkyMSUIComponents.swift`**（新建）
   - 集中放 `SkyMSInnerPanel`、`SkyMSSectionLabel`、`SkyMSLookPrimaryButtonStyle`、`SkyMSLookSwitchStyle`、`SkyMSLookHeaderButtonStyle`、`SkyMSMiniBar` 等从 SkyCC 去业务化的组件。
   - 命名以 `SkyMS` 开头，避免与现有 `SkyMSPrimaryButtonStyle`、`SkyMSCardModifier` 重名。
3. **`SkyMSCard.swift`**（可选新建）
   - 引入带标题栏的 `SkyMSCard`，签名对齐 SkyCC：`title`、`badge`、`trailing`、`content`。
   - 替换现有 `SectionBox` 或逐步替换各页 `skyMSCard()` 调用，不一次性大改业务 View。
4. **`SkyPalettePicker.swift`**（可选）
   - 仅当 SkyMS 出现配色/灯效/主题自定义需求时再迁入。

## 4. 分阶段实施顺序

### 阶段 0：图标资源（本轮已完成）

- 新图标包：`/Users/skyone/Downloads/SkyMS-macOS-Icon.zip`，解压参考 `/tmp/SkyMS-macOS-Icon`。
- 已替换：
  - `packaging/assets/AppIcon.iconset/` + `packaging/assets/AppIcon.icns`（Default 主图标，`iconutil` 生成）。
  - `packaging/assets/SkyMS-Logo.png/@2x/@3x`：取 `Brand/Wordmark/logo-combo-horizontal-transparent.png`，保持 146×56 逻辑画布（146/292/438 × 56/112/168）。
  - `packaging/assets/SkyMS-MenuBar.png/@2x/@3x`：取 `MenuBar/Color/MenuBar-master.png` 生成 22/44/66，匹配 `SkyMSBrandAssets` 现有 22pt 逻辑尺寸。
- 保持不变：`CFBundleIconFile = AppIcon`、`CFBundleIdentifier = com.skyone.skyms`、应用名 `Sky MS`、资源文件名与 `App.swift` 加载逻辑。
- 构建验证：运行 `SkyMS/scripts/build_app.sh`，确认 `Sky MS.app/Contents/Resources/AppIcon.icns` 与 `SkyMS-Logo*`、`SkyMS-MenuBar*` 均已更新，启动后检查 Dock 图标、侧边栏 Logo、菜单栏图标。

### 阶段 1：Token 与卡片底色（已完成）

- 在 `SkyMSDesign.swift` 增加 `skyHueGradient`。
- 更新 `SkyMSCardModifier` 普通路径不透明度到 SkyCC 新值，消除不同页面卡片底色深浅不一。
- 验收：浅色/深色模式下抽 3 个页面截图对比，卡片底色一致、文字对比度足够。

### 阶段 2：通用控件（已完成）

- 迁入 `SkyMSLookPrimaryButtonStyle`（24 高）、`SkyMSLookSwitchStyle`、`SkyMSLookHeaderButtonStyle`、`SecondaryButton(width:)`、`SkyMSInnerPanel`、`SkyMSSectionLabel`。
- 不删除旧样式，先与新样式并存；逐页替换按钮/开关/内嵌区。
- 验收：同一行按钮与开关右缘对齐；主按钮/刷新按钮/胶囊高度一致；无控件被裁切。

### 阶段 3：页头与侧栏一致性（已完成）

- 对照 SkyCC `pageToolbarHeader`，把 SkyMS `skyMSPageHeader` 的标题字号（21 bold）、图标块（44×44）、trailing 右对齐、macOS 26 `safeAreaBar` 参数完全对齐。
- 核对侧边栏页面名与页头标题逐字一致。
- 验收：1020 宽下页头不换行、不遮挡内容；切页标题栏高度不跳。

### 阶段 4：卡片规范（已完成标题栏与底色统一，按页继续细化）

- 引入 `SkyMSCard` 标题栏：3×14 渐变竖条 + 13.5 semibold 标题 + 可选 badge/trailing。
- 第一批替换页面：模型管理、MSST、SVC、环境、工具（按实际页面密度从简单到复杂）。
- 卡片内二级分组统一为 `SkyMSSectionLabel`；横向数据条使用 `MiniBar(gradient: true)` 或 `StackedBar`。
- 验收：卡片标题风格全站一致；同排卡片等高；无卡片内套阴影卡片。

### 阶段 5：响应式与窄宽度（已完成 1020 基准适配）

- 最小窗口按 1020×820 作为基准做截图验收（SkyMS `minWidth` 已从 1080 调整为 1020）。
- 多列指标、参数行在窄宽度使用 `lineLimit(1)` + `minimumScaleFactor` 或自适应列布局，不隐藏关键标签。
- `TwoCol` 使用 `GridItem(.adaptive(minimum: 360))`：窄宽度自动降为单列；路径输入框改为可收缩宽度，路径按钮禁止文字压缩。
- 长路径/长模型名使用中间截断（`truncationMode(.middle)`）并配 `.help(...)` 完整文本。
- 验收：1020 宽下无横向滚动、无文字截成半个字、无按钮溢出。

### 阶段 6：自定义调色板（按需）

- 若后续给 SkyMS 增加主题色/频谱配色/灯效设置，直接迁入 `SkyPalettePicker.swift`，替换所有原生 `ColorPicker`。

## 5. 风险与约束

- **Swift 编译方式**：SkyMS 使用 `xcrun swiftc` 直接编译 `app-src/*.swift`，没有 Xcode 工程与 Asset Catalog；新增 Swift 文件放进 `app-src/` 即可被 `build_app.sh` 的 `*.swift` 自动纳入，但需注意文件内不能引用不存在的模块。
- **macOS 版本 API**：`safeAreaBar`、`glassEffect` 等仅在 macOS 26 可用，必须保留 `if #available(macOS 26.0, *)` 分支。
- **命名冲突**：SkyMS 已有 `SkyMSTheme`、`SkyMSPrimaryButtonStyle`、`SkyMSToggleChipStyle`、`SkyMSRefreshButton`、`SkyMSCardModifier`；迁移组件统一加 `SkyMS` 前缀并先 grep 检查。
- **毛玻璃壳层**：SkyMS 已有 `SkyMSPageBackgroundModifier` 和侧栏 `skyMSSidebarGlass`，不要直接引入 SkyCC 的 `SkinCenter`，卡片玻璃分支保持不启用。
- **资源名不可改**：`App.swift` 的 `SkyMSBrandAssets` 直接按 `SkyMS-MenuBar`、`SkyMS-Logo` 及 `@2x/@3x` 加载；替换图片时保留文件名和逻辑尺寸。
- **业务逻辑零改动**：引擎路径、Python 桥接、模型扫描、推理参数不在本 UI 改版范围内。
- **图标深色外观**：当前 `AppIcon.icns` 使用 Default 图标（与 SkyCC 一致）；若系统深色模式需要单独深色图标，需要扩展为 Asset Catalog 或动态切换，不在本轮范围内。

## 6. 验收清单

- [x] `zsh SkyMS/scripts/build_app.sh` 构建成功。
- [x] Dock、访达、关于窗口显示新应用图标。
- [x] 侧边栏顶部显示新版横版 Logo，无锯齿、无拉伸。
- [x] 菜单栏显示新版彩色均衡器声波图标。
- [x] 浅色/深色模式下卡片底色一致、描边清晰（本轮验证深色；浅色按同一参数生效）。
- [x] 页头图标块、标题字号、右侧操作对齐与 SkyCC 一致。
- [x] 侧边栏页面名与页头标题逐字一致。
- [x] 1020×820 最小宽度下主要页面无标签重叠、按钮截断或布局空洞（已截图验证人声分离/歌声转换/一键翻唱/歌曲改词/音源/模型训练/模型管理/小工具/环境依赖）。
- [x] 未改动 Bundle ID、应用名、启动脚本、引擎路径与业务逻辑。
## 7. 2026-12-19 对齐 SkyCC Next（已落地）

- 卡片表面：`SkyMSCardModifier` 改为 18 continuous 圆角、单层半透底（mistTint 0.38/0.66）+ 柔光（黑 0.06 / 白 0.16）+ 统一提亮（白 0.065/0.04）+ 轻描边（white 0.20/0.68），去掉多层渐变与大阴影；内嵌面板改 12 圆角、2.5%/4.8% 底 + 7%/8% 描边。
- 卡片标题栏：`SectionBox` 28×28 图标块/3×14 渐变竖条 + 14.5 semibold 标题 + 13pt 内容间距，统一 16 内边距。
- 侧栏：底色与卡片同一套参数（mistTint 0.38/0.66 + 柔光 0.06/0.16）；新增 `SkyMSSidebarChromeClearer` 清理 macOS 26 `NSBlurryAlleywayView` / `NSContainerConcentricGlassEffectView` 附加壳；底部状态条去掉独立底板，与页面底色一致。
- 紧凑密度：各页内容区统一 `.padding(16)`，RunProgress/CompactLog 横向 16，去掉全局大范围 `withAnimation` 展开动画。
- 性能：`Backend` / `AppState` 迁 `@Observable`，日志/进度刷新只重算读取该属性的小块；侧栏底部状态抽成独立 `SidebarStatusFooter`，不再带着根视图重算。
- 验证：`scripts/build_app.sh` 构建成功，1020×732 实机检查人声分离/歌声转换/模型管理/歌曲改词页面：半透卡片、侧栏亮度、紧凑边距与页头模糊正常。
- SkyMS 提交：分支 `ui/apple-design`（gitee 已推送，github 网络超时）。
