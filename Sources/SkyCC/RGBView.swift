import SwiftUI

/// 键盘灯效页：键盘灯效 / 逐键投影 / 海岸灯 / 记忆恢复
///
/// 【2.8.8 用户要求】
///   · 「动态灯效」标题改「键盘灯效」
///   · 「恢复原厂 7 色」按钮文字改「恢复」
///   · 删掉「白平衡」整段（原厂没有这个入口，且标定后颜色反而不准）
///   · 逐键自定义补上键盘投影：点哪个键、就点亮哪个颜色
///   · 海岸灯加一个总开关（开 = 回到上次的轮换/固定色，关 = CTRL_OFF）
///   · 修 bug：调完亮度滑条会跳回 0% / 1%（芯片回读把颜色的 G 通道当亮度）
///
/// 硬性约束：本页**所有**写硬件的动作只能由用户点击/拖动产生。
/// 程序化回读一律直接改 @State，绝不经过 onChange —— 否则一进页面就
/// 把界面默认值（比如「彩虹」「75%」）当成用户操作写进键盘。

struct RGBView: View {
    @EnvironmentObject var backend: BackendService
    @Environment(MonitorStore.self) var store

    /// 逐键矩阵规格（与芯片一致：6 行 × 21 列 = 126 个位置）
    private static let keyRows = 6
    private static let keyCols = 21

    /// 键盘上的一个键（2026-10-25 按原厂键位表重建）
    ///
    /// 来源：Intel NUC Software Studio 的 `KeyMapUS`（`MobileKeyboardLedMgr.dll`，
    /// 即原厂自己用的表）。一行固定 16 个网格位，`leds` 是该键实际点亮的 LED 索引
    /// （绝对索引 = 行×21 + 列）。大键占多位：左 Shift 3 位 3 颗灯，Enter / Tab /
    /// Caps / 空格等占多位但只有 1…2 颗灯，与真机一致。
    private struct KeyDef {
        var label: String
        var span: Int
        var leds: [Int]
    }

    /// 选中的键（键位下标，非 LED 下标）
    private struct KeyPick: Equatable { var row: Int; var idx: Int }

    private static func k(_ label: String, _ led: Int, _ span: Int = 1) -> KeyDef {
        KeyDef(label: label, span: span, leds: [led])
    }

    /// US 布局，6 行各 16 个网格位（ESC 行在最上 = LED 第 1 行）
    private static let layout: [[KeyDef]] = [
        [k("esc", 0), k("F1", 1), k("F2", 2), k("F3", 3), k("F4", 4), k("F5", 5),
         k("F6", 6), k("F7", 7), k("F8", 8), k("F9", 9), k("F10", 10), k("F11", 11),
         k("F12", 12), k("ins", 13), k("srlk", 14), k("del", 15)],
        [k("`", 21), k("1", 22), k("2", 23), k("3", 24), k("4", 25), k("5", 26),
         k("6", 27), k("7", 28), k("8", 29), k("9", 30), k("0", 31), k("-", 32),
         k("=", 33), KeyDef(label: "⌫", span: 2, leds: [35]), k("home", 36)],
        [KeyDef(label: "tab", span: 2, leds: [42]),
         k("Q", 44), k("W", 45), k("E", 46), k("R", 47), k("T", 48), k("Y", 49),
         k("U", 50), k("I", 51), k("O", 52), k("P", 53), k("[", 54), k("]", 55),
         k("\\", 56), k("pgup", 57)],
        [KeyDef(label: "caps", span: 2, leds: [63]),
         k("A", 65), k("S", 66), k("D", 67), k("F", 68), k("G", 69), k("H", 70),
         k("J", 71), k("K", 72), k("L", 73), k(";", 74), k("'", 75),
         KeyDef(label: "⏎", span: 2, leds: [76, 77]), k("pgdn", 78)],
        [KeyDef(label: "shift", span: 3, leds: [84, 85, 86]),
         k("Z", 87), k("X", 88), k("C", 89), k("V", 90), k("B", 91), k("N", 92),
         k("M", 93), k(",", 94), k(".", 95), k("/", 96),
         k("shift", 97), k("↑", 98), k("end", 99)],
        [KeyDef(label: "ctrl", span: 2, leds: [105]), k("fn", 107), k("⌘", 108),
         k("alt", 109), KeyDef(label: "space", span: 5, leds: [112]),
         k("alt", 115), k("menu", 116), k("ctrl", 117),
         k("←", 118), k("↓", 119), k("→", 120)],
    ]

    // MARK: - 灯效草稿
    @State private var effect: String = "rainbow"
    @State private var effectSpeed: Double = 5
    /// 亮度百分比（0…100）。以前是 L1…L4 等级，2.8.3 起改滑条。
    @State private var effectBright: Double = 75
    /// 方向：1 右 / 2 左 / 3 上 / 4 下（只有波浪 / 跑马灯 / 极光有意义）
    @State private var effectDirection: Double = 1
    /// 灯效草稿是否被改过（改过就不再被轮询回读覆盖）
    @State private var effectDirty = false

    private var effects: [(String, String)] {
        KeyboardCatalog.meEffects.map { (KeyboardCatalog.key(for: $0), $0.title) }
    }

    /// 当前灯效（用于取原厂的颜色的个数 / ColorIndex / 是否支持方向）
    private var currentEffect: KeyboardEffect {
        KeyboardCatalog.effect(forName: effect) ?? .rainbow
    }
    /// 这个灯效要用几个颜色 —— 原厂写死 0/1/3/7，**不是**用户随便调的滑块。
    private var paletteSize: Int { KeyboardCatalog.colorCount(currentEffect) }
    /// 界面始终展示调色板：不需要下发的灯效按 7 色默认色板展示。
    private var paletteDisplayCount: Int { paletteSize == 0 ? 7 : paletteSize }
    /// 是不是逐键自定义（0x33）：这个模式不用调色板，改用键盘投影
    private var isKeymap: Bool { currentEffect == .userMode }

    // 灯效颜色：固定 7 个槽位（原厂 ColorBlock 的 7 色默认调色板），
    // 实际下发几个由当前灯效决定（见 paletteSize）。
    @State private var palette: [Color] = KeyboardCatalog.defaultPalette.map {
        Color(hex: UInt32(($0.0 << 16) | ($0.1 << 8) | $0.2))
    }

    // MARK: - 逐键投影（2.8.8 新增，2026-10-25 换成真实键盘布局）
    /// 6 行 × 21 列的逐键颜色草稿（LED 级，下标 = 行×21 + 列）
    @State private var keymap: [[Color]] = Array(
        repeating: Array(repeating: Color(hex: 0x000000), count: 21), count: 6)
    /// 当前选中的键（键位下标，非 LED 下标）
    @State private var picked: KeyPick?
    /// 笔刷色：点投影里的键就用这个颜色
    @State private var brush: Color = Color(hex: 0x00A0FF)

    // MARK: - 海岸灯（2.8.3 从控制页搬入）
    @State private var lbMode: String = "cycle"       // cycle / static / off
    @State private var lbColor: Color = .blue
    /// 关灯前的模式，用来让开关「开」时回到原来的观感
    @State private var lbLastMode: String = "cycle"
    /// 海岸灯草稿是否被改过（草稿期间不被 5 秒回读覆盖）
    @State private var lbDirty = false
    /// 固定色选择后直接下发的防抖任务（色板拖动时 onChange 会连发，
    /// 停止 350ms 后才写一次 EC，2026-11-14 用户要求去掉「确定生效」按钮）
    @State private var lbColorTask: Task<Void, Never>?
    /// 睡眠展示（移植文档 §3.4）：接电源睡觉时灯带展现灯效。EC 0x748 bit3 反逻辑。
    @State private var lbBreathing = true

    // 键盘灯总开关（2026-11-14 用户要求：样式与海岸灯开关一致）
    @State private var kbOn = true

    // 灯效全量列表放在弹出窗口里，卡片本身只保留首行预览
    @State private var showEffects = false
    /// AP 心跳（EC 0x741 bit0）：控制中心在线标志。真实值从 EC 读，不信偏好 ——
    /// 守夜可能被 FAN_ABNORMAL 挡住没补写，界面要显示 EC 现在的态度。
    @State private var apPresent = true

    // X15 LAPAC（Arc）旧版 EC 键盘：没有 ITE 全键 HID，用 /api/x15kbd 做开关/亮度/彩虹/颜色。
    @State private var x15Kbd: [String: Any] = [:]
    @State private var x15KbdBusy = false

    // 2.8.9：卡片说明默认隐藏（实验性页放行）
    @Environment(\.hideCardSubs) private var hideCardSubs

    // 2026-11-14（用户要求，首帧记忆）：构造时同步读软件记忆镜像，首帧即上次选择。
    // 灯效草稿的真值在 helper 的 profile 存档（异步），但 UI 每次采用存档后都会
    // 把草稿抄进 UserDefaults（见 syncFromBackend 尾部的 mirrorDraft()），
    // 所以 init() 从镜像读出来的就是上次应用的状态；EC/存档回读对不上时再可见校正。
    init() {
        let initialEffect = UIControlPrefs.string(UIControlPrefs.K.rgbEffect) ?? "rainbow"
        _effect = State(initialValue: initialEffect)
        _effectSpeed = State(initialValue: Double(UIControlPrefs.int(UIControlPrefs.K.rgbSpeed) ?? 5))
        _effectBright = State(initialValue: Double(UIControlPrefs.int(UIControlPrefs.K.rgbBright) ?? 75))
        _effectDirection = State(initialValue: Double(UIControlPrefs.int(UIControlPrefs.K.rgbDirection) ?? 1))
        // 调色板镜像：7 色 × 6 位 hex = 42 字符；解析失败就落到默认调色板
        if let p = UIControlPrefs.string(UIControlPrefs.K.rgbPalette), p.count == 42 {
            var pal: [Color] = []
            for i in stride(from: 0, to: 42, by: 6) {
                pal.append(Color(hex: Self.hexAt(p, i) ?? 0))
            }
            _palette = State(initialValue: pal)
        } else if KeyboardCatalog.effect(forName: initialEffect) == .single {
            var pal = KeyboardCatalog.defaultPalette.map {
                Color(hex: UInt32(($0.0 << 16) | ($0.1 << 8) | $0.2))
            }
            pal[0] = .white
            _palette = State(initialValue: pal)
        }
        // 逐键矩阵镜像：126 键 × 6 位 hex = 756 字符（行优先）
        if let k = UIControlPrefs.string(UIControlPrefs.K.rgbKeymap), k.count == 756 {
            var idx = 0
            var rows: [[Color]] = []
            for _ in 0..<6 {
                var row: [Color] = []
                for _ in 0..<21 {
                    row.append(Color(hex: Self.hexAt(k, idx) ?? 0))
                    idx += 6
                }
                rows.append(row)
            }
            _keymap = State(initialValue: rows)
        }
        // 海岸灯 / 键盘灯总开关 / AP 心跳 / 睡眠展示
        _lbMode = State(initialValue: UIControlPrefs.string(UIControlPrefs.K.lightbarMode) ?? "cycle")
        if let hex = UIControlPrefs.string(UIControlPrefs.K.lightbarHex), hex.count == 6,
           let v = UInt32(hex, radix: 16) {
            _lbColor = State(initialValue: Color(hex: v))
        }
        _lbLastMode = State(initialValue: UIControlPrefs.string(UIControlPrefs.K.lightbarMode) ?? "cycle")
        _lbBreathing = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.lightbarBreathing) ?? true)
        _kbOn = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.rgbKbOn) ?? true)
        _apPresent = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.apbeat) ?? true)
    }

    /// 镜像字符串里取第 slot 个 6 位 hex（RGB）→ UInt32；越界/非 hex 返回 nil
    private static func hexAt(_ s: String, _ slot: Int) -> UInt32? {
        let a = s.index(s.startIndex, offsetBy: slot)
        let b = s.index(a, offsetBy: 6)
        guard b <= s.endIndex, let v = UInt32(s[a..<b], radix: 16) else { return nil }
        return v
    }

    @StateObject private var locks = EditLocks()
    /// 音乐律动引擎（2026-10-25：固件 0x22 不自带动画，靠它抓系统音频实时上色）
    @ObservedObject private var music = MusicEngine.shared

    private var rgbAvailable: Bool { store.rgb["available"] as? Bool ?? false }
    private var lightbarAvailable: Bool { store.lightbar["available"] as? Bool ?? false }
    /// 海岸灯不可用的真实原因（2.8.12）：ok / stale / read / kext
    private var lightbarReason: String {
        if !backend.kextLoaded { return "kext" }
        return store.lightbar["reason"] as? String ?? "ok"
    }
    /// 快照读回来了没有 —— 没读回来之前控件置灰，避免界面的默认值被当成 EC 真值
    private var synced: Bool { !store.rgb.isEmpty }
    private var isX15: Bool { PlatformSupport.isX15 }
    private var isX15Arc: Bool { PlatformSupport.isX15Arc }
    private var x15KbdAvailable: Bool { (x15Kbd["available"] as? Bool) ?? false }
    private var x15KbdOn: Bool { (x15Kbd["enabled"] as? Bool) ?? true }
    private var x15KbdBright: Double { Double((x15Kbd["brightness"] as? NSNumber)?.intValue ?? 2) }
    private var x15KbdRainbow: Bool { (x15Kbd["rainbow"] as? Bool) ?? false }
    private var x15KbdColor: Color {
        let hex = (x15Kbd["hex"] as? String) ?? "ffffff"
        return Color(hex: UInt32(hex, radix: 16) ?? 0xFFFFFF)
    }

    var body: some View {
        GeometryReader { _ in
            PageScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                    if isX15Arc {
                        x15LegacyKeyboardCard
                    } else if !rgbAvailable {
                        unavailableCard
                    } else {
                        // 灯光总览卡已按用户要求移除（2026-12-18），直接进键盘灯效行
                        // 键盘灯效行（2026-11-18 二次修正）：改用自定义 Layout——
                        // 之前的「探针 + frame(height:)」有反馈死循环：探针量到的是
                        // 已被撑高后的高度，撑→缩→再撑反复横跳，卡在撑高状态时
                        // 卡内留出一大块空白（用户实测）。RGBRowLayout 在布局层
                        // 直接量自然高，无状态、无回路；2026-11-18 三次修正：量高
                        // 改按实际摆放宽（LazyVGrid 在 unspecified 宽下会量出
                        // 一列竖排的离谱高值，展开灯效列表后卡内空一大块）。
                        RGBRowLayout(trailingFraction: 0.5, spacing: 10, alignBottoms: true) {
                            effectCard
                            VStack(spacing: 10) {
                                lightbarCard
                                    .fixedSize(horizontal: false, vertical: true)
                                deviceCard
                            }
                        }
                    }
                }
                .padding(16)
            }
            // 2026-12-19 用户反馈：展开灯效列表后内容超过一屏、滚动条出现会把右侧
            // 16pt 边距吃掉。用 .never 彻底不画滚动指示器（实测本机 macOS 26 上
            // .hidden 仍会画原生 scroller，.never 才隐藏），展开/收起时内容宽度与
            // 右侧边距保持恒定（滚轮/触控板滚动不受影响）。
            }
        .platformScoped(compact: false)
        .pageToolbarHeader(title: "灯光矩阵",
                           sub: isX15Arc
                                ? "键盘背光 · X15 LAPAC 旧版 EC 0x07EA/0x07EB · 无海岸灯"
                                : (isX15 ? "键盘 RGB · ITE 8291 HID / 海岸灯 · X15 EC 0x0749-0x074B"
                                         : "键盘 RGB · ITE 8291 · USB HID 直写 / 海岸灯 · EC 0x0748-0x074B"),
                           icon: "keyboard") {
            HStack(spacing: 6) {
                if isX15Arc {
                    badge(on: x15KbdAvailable, onText: "EC 键盘", offText: "键盘离线")
                } else {
                    badge(on: rgbAvailable, onText: "键盘在线", offText: "键盘离线")
                    badge(on: lightbarAvailable, onText: "海岸灯可用", offText: "海岸灯离线")
                }
                if !synced {
                    Text("读取中…")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.dim2)
                }
            }
        }

        .onAppear {
            guard PlatformSupport.isSupported else { return }
            // 2.8.15：海岸灯没有软件记忆，状态只能从 EC 读。进灯效页读一次，
            // 切走即停（lightingPages 门控 slowLoop）。键盘灯效仍读存档。
            store.demandLighting(true, page: "lighting")
            syncFromBackend()
            Task { await store.refreshLightingOnce(backend) }
            // AP 心跳只有一次 EC 读（~65ms），进页读一把，之后以本地状态为准
            Task { await refreshAPBeat() }
            if isX15Arc { Task { await refreshX15Kbd() } }
        }
        .task {
            // 只有 X15 Arc 需要每 3 秒轮询旧版 EC 键盘状态；其它机型不挂空循环。
            guard PlatformSupport.isSupported, isX15Arc else { return }
            while !Task.isCancelled {
                if NSApp.isActive { await refreshX15Kbd() }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        .onDisappear {
            store.demandLighting(false, page: "lighting")
        }
        .onChange(of: store.lightingRevision) { _, _ in syncFromBackend() }
        .toastOverlay()
    }

    private func badge(on: Bool, onText: String, offText: String) -> some View {
        StatusPill(text: on ? onText : offText,
                   color: on ? Theme.green : Theme.red,
                   dot: true)
    }

    /// X15 LAPAC（Arc）：官方控制台用旧版 EC 键盘路径，只有开关 / 亮度 0-4 / 彩虹 / 单色。
    private var x15LegacyKeyboardCard: some View {
        Card(title: "键盘背光", icon: "keyboard.fill", tint: Theme.blue, contentPadding: 12, trailing: {
            Chip(text: x15KbdOn ? "已开启" : "已关闭", color: x15KbdOn ? Theme.blue : Theme.dim2)
        }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("键盘灯").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.txt)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { x15KbdOn },
                        set: { v in Task { await applyX15Kbd(["enabled": v]) } }))
                        .toggleStyle(SkyMSLookSwitchStyle())
                        .tint(Theme.blue)
                        .labelsHidden()
                }
                .disabled(!x15KbdAvailable || x15KbdBusy)
                .opacity((!x15KbdAvailable || x15KbdBusy) ? 0.55 : 1)

                HStack {
                    Text("省电模式").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.txt)
                    Spacer()
                    Toggle("", isOn: powerSavingBinding)
                        .toggleStyle(SkyMSLookSwitchStyle())
                        .tint(Theme.green)
                        .labelsHidden()
                }
                .disabled(!backend.kextLoaded)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text("亮度").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.txt)
                        Spacer()
                        SegmentedPicker(options: [(0.0, "0"), (1.0, "1"), (2.0, "2"), (3.0, "3"), (4.0, "4")],
                                        selection: Binding(
                                            get: { x15KbdBright },
                                            set: { v in Task { await applyX15Kbd(["brightness": Int(v)]) } }))
                            .frame(width: 220)
                    }
                    HStack {
                        Text("彩虹灯效").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.txt)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { x15KbdRainbow },
                            set: { v in Task { await applyX15Kbd(["rainbow": v]) } }))
                            .toggleStyle(SkyMSLookSwitchStyle())
                            .tint(Theme.blue)
                            .labelsHidden()
                    }
                    HStack {
                        Text("单色").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.txt)
                        Spacer()
                        ColorPicker("", selection: Binding(
                            get: { x15KbdColor },
                            set: { c in Task { await applyX15Kbd(["hex": c.toHex()]) } }))
                            .labelsHidden()
                            .disabled(x15KbdRainbow)
                            .opacity(x15KbdRainbow ? 0.4 : 1)
                    }
                }
                .disabled(!x15KbdAvailable || x15KbdBusy)
                .opacity((!x15KbdAvailable || x15KbdBusy) ? 0.55 : 1)

                Divider().overlay(Theme.line)
                Text("NUC X15 LAPAC71G/H（Arc）没有 ITE 全键 HID 与海岸灯；这里走官方旧版 EC 键盘：0x07EA/0x07EB 状态、0x0769-0x076B / 0x07EC-0x07EE 颜色。")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .skyMSInnerPanel(radius: Tile.panelRadius)
        }
    }

    private func refreshX15Kbd() async {
        guard let d = try? await backend.getJSON("/api/x15kbd") as? [String: Any] else { return }
        await MainActor.run { x15Kbd = d }
    }

    private func applyX15Kbd(_ patch: [String: Any]) async {
        await MainActor.run { x15KbdBusy = true }
        let r = await backend.post("/api/x15kbd", patch)
        if let st = r["status"] as? [String: Any] {
            await MainActor.run { x15Kbd = st }
        } else {
            await refreshX15Kbd()
        }
        if r["ok"] as? Bool != true {
            showToast("失败：\(BackendService.string(r, "error") ?? "未知")")
        }
        await MainActor.run { x15KbdBusy = false }
    }

    private var unavailableCard: some View {
        Card(title: "设备状态", icon: "exclamationmark.triangle.fill", tint: Theme.amber, contentPadding: 12) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard.badge.ellipsis").foregroundStyle(Theme.amber)
                Text(BackendService.string(store.rgb, "error")
                     ?? "未检测到 ITE 8291 键盘灯设备（内屏盖屏 / 外接键盘时 HID 路径变化属正常）")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.dim)
            }
        }
    }


    private func lightingMetricTile(title: String, value: String, subtitle: String,
                                    icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tint.opacity(0.16))
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 22, height: 22)
                Text(title).font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.dim2).lineLimit(1)
                Spacer(minLength: 0)
            }
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.txt)
                .lineLimit(1)
            if !hideCardSubs {
                Text(subtitle).font(.system(size: 9.5)).foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
        .skyMSInnerPanel(radius: Tile.radius)
    }

    /// 灯光页通用控制磁贴：图标块 + 标题/说明 + 右侧开关。
    private func rgbControlTile(icon: String, tint: Color, title: String, subtitle: String,
                                isOn: Binding<Bool>, disabled: Bool = false) -> some View {
        let on = isOn.wrappedValue
        return HStack(spacing: 9) {
            IconGlyph(icon: icon, tint: tint, strength: 0.20, inactive: !on)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .toggleStyle(SkyMSLookSwitchStyle())
                .tint(tint)
                .labelsHidden()
                .disabled(disabled)
        }
        .tileShell(h: 10, v: 8)
    }

    /// 灯光页通用二选一磁贴：图标 + 标题 + 一句说明，选中态用档位色描边。
    private func rgbChoiceTile(title: String, subtitle: String, icon: String,
                               tint: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                IconGlyph(icon: icon, tint: tint, size: 24, strength: 0.20, inactive: !selected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.txt).lineLimit(1)
                    if !hideCardSubs {
                        Text(subtitle).font(.system(size: 9.5))
                            .foregroundStyle(Theme.dim2).lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .tileShell(h: 8, v: 6)
            .overlay(RoundedRectangle(cornerRadius: Tile.radius, style: .continuous)
                .strokeBorder(selected ? tint.opacity(0.55) : .clear, lineWidth: 0.8))
            .contentShape(RoundedRectangle(cornerRadius: Tile.radius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var effectCard: some View {
        Card(title: "键盘灯效", icon: "keyboard", tint: Theme.blue, contentPadding: 12, trailing: {
            Chip(text: kbOn ? "已开启" : "已关闭", color: kbOn ? Theme.blue : Theme.dim2)
        }) {
            // 键盘灯总开关（2026-12-18 Next：改为整宽控制磁贴，与海岸灯/AP 心跳一致）
            rgbControlTile(icon: "keyboard.fill", tint: Theme.blue,
                           title: "启用键盘灯", subtitle: "",
                           isOn: kbOnBinding, disabled: !rgbAvailable)

            powerSavingTile

            Divider().overlay(Theme.line)

            // 灯效按钮：卡片内只显示首行预览，完整列表在弹出窗口里。
            effectGrid()
                .frame(maxHeight: 34, alignment: .top)
                .clipped()

            effectToggleButton

            Divider().overlay(Theme.line)

            effectSpeedBrightRow

            // 方向：只有波浪 / 跑马灯 / 极光在原厂里带方向字节，其余写 0
            if KeyboardCatalog.supportsDirection(currentEffect) {
                HStack(spacing: 10) {
                    Text("方向").font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                        .foregroundStyle(Theme.dim).frame(width: 34, alignment: .leading)
                    SegmentedPicker(options: [(1.0, "右"), (2.0, "左"), (3.0, "上"), (4.0, "下")],
                                    selection: directionBinding)
                        .frame(maxWidth: 280)
                    Spacer(minLength: 0)
                }
            }

            // 行内等高时由 Spacer 吸收余量，让调色板/按钮行仍贴卡片底部 12pt
            Spacer(minLength: 0)

            Divider().overlay(Theme.line)

            if isKeymap {
                keymapSection
            } else {
                paletteSection
            }

            effectFootNote

            effectMusicStatus
        }
    }

    /// 灯效列表入口：点击弹出完整灯效列表，不在卡片内展开。
    private var effectToggleButton: some View {
        Button {
            showEffects.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right.circle")
                    .font(.system(size: 11))
                Text("展开全部 \(effects.count) 种灯效")
                    .font(.system(size: 11.5, weight: .medium))
                Spacer(minLength: 0)
                Text("当前 · \(effectName(effect))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
            .foregroundStyle(Theme.dim)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showEffects, arrowEdge: .top) {
            effectsPopover
        }
    }

    private var effectsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("全部灯效")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Text("\(effects.count) 种")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Theme.dim2)
                Spacer(minLength: 4)
                Text("当前 · \(effectName(effect))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
            }
            effectGrid(closeOnPick: true)
        }
        .padding(12)
        .frame(width: 460)
    }

    /// 速度 + 亮度两条滑条（从 effectCard 拆出）
    private var effectSpeedBrightRow: some View {
            // 速度 + 亮度：两条滑条并排，占满整行
        HStack(spacing: 16) {
            // 【2026-11-11 用户实测纠正】固件 speed 字节是**反序**的：1 = 最快，
            // 10 = 最慢（原厂 `Translate_ITE_SpeedValue` 的档位表 {10,7,5,3,1}
            // 也是把「最快」映射到 1）。界面速度统一成 1 最慢 … 10 最快，
            // 滑条展示值和固件 effectSpeed 用 11 - x 换算。
            sliderRow(title: "速度", value: speedBinding, range: 1...10, tint: Theme.cyan,
                      display: "\(Int(11 - effectSpeed))")
            sliderRow(title: "亮度", value: brightBinding, range: 0...100, tint: Theme.amber,
                      display: "\(Int(effectBright))%")
        }
    }

    /// 灯效卡底部说明文字（从 effectCard 拆出）
    @ViewBuilder
    private var effectFootNote: some View {
            if !hideCardSubs {
            Text(isKeymap
                 ? "逐键自定义会先发 0x08（固件码 0x33）进入逐键模式，再按 6 行 × 21 列逐行写 64 字节行数据；颜色同样先过原厂补偿。"
                 : (currentEffect == .single
                    ? "单色常亮走逐键模式：先发 0x08（固件码 0x33）进 UserMode，再把 6 行 × 21 列全部灌成同一个颜色。"
                      + "原厂 StaticMode 就是这么做的 —— 固件码 0x01 在本机 19.x 固件上不生效。"
                    : "颜色先写命名色槽位 1-\(paletteSize)（HID 0x14），再发 0x08；"
                      + "0x08 的颜色字节写的是 ColorIndex（None/Single/Circular），不是颜色个数。"
                      + "颜色会先过原厂补偿表，所以纯白在 EC 里是 255,50,170 而不是 255,255,255。"))
                .font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 音乐律动状态行（从 effectCard 拆出）
    @ViewBuilder
    private var effectMusicStatus: some View {
            // 音乐律动的状态（固件 0x22 不会自己动，真正的分析在 MusicEngine）
        if currentEffect == .music {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(music.running
                              ? (music.hint == nil ? Theme.green : Theme.amber)
                              : Theme.dim2)
                        .frame(width: 6, height: 6)
                    Text(music.running
                         ? "运行中 · 跟随系统输出（21 段频谱条 · 左低右高）"
                         : (music.lastError.map { "未启动：\($0)" }
                            ?? "点「应用」开始抓取系统输出"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(music.running ? Theme.dim : Theme.amber)
                    Spacer(minLength: 0)
                }
                if let h = music.hint {
                    HStack(alignment: .top, spacing: 8) {
                        Text(h + "。授权后回来再点一次「应用」；仍无声就重启控制台。")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.amber)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        SecondaryButton(title: "去授权", icon: "lock.open", tint: Theme.blue) {
                            MusicEngine.openPrivacySettings()
                        }
                    }
                }
            }
        }
    }

    /// 灯效按钮网格（自适应 4-5 列，窗口收窄回落 3 列）；弹窗中选中后自动关闭。
    private func effectGrid(closeOnPick: Bool = false) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(effects, id: \.0) { eff in
                let active = effect == eff.0
                Button {
                    effect = eff.0
                    if KeyboardCatalog.effect(forName: eff.0) == .single {
                        palette[0] = .white
                    }
                    effectDirty = true
                    if closeOnPick { showEffects = false }
                } label: {
                    Text(eff.1)
                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? .white : Theme.dim)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? AnyShapeStyle(SkyCCMTheme.accentGradient) : AnyShapeStyle(Color.primary.opacity(0.04))))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(active ? Color.white.opacity(0.24) : Color.primary.opacity(0.07), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 「应用」按钮（2026-11-14 用户要求改名，去掉右边的说明/提示小字）。
    /// 与小标题同一行、右对齐；无改动时降透明度提示「当前无待下发草稿」。
    private var applyButton: some View {
        Button {
            Task { await applyEffectConfirmed() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 11))
                Text("应用")
            }
        }
        .buttonStyle(SkyMSLookPrimaryButtonStyle())
        .opacity(effectDirty ? 1 : 0.5)
    }

    /// 键盘灯总开关（2026-11-18 定案）：
    /// 关 = CTRL_OFF，存档只置 enabled=false（灯效选项原样保留）；
    /// 开 = /api/rgb/apply 把存档灯效覆盖回去。
    private var kbOnBinding: Binding<Bool> {
        Binding(get: { kbOn }, set: { on in
            kbOn = on
            // 【2026-11-18 修复】锁住轮询回读：点「开」后 UI 里 store 还是上一拍
            // 旧快照（灯 off 状态），不锁的话 syncFromBackend 会把开关刷回关，
            // 等下一拍新快照到了又变回开（实测闪关再闪开）。4s 覆盖两拍。
            locks.lock("kbOn", 4)
            Task { await setKeyboardLight(on) }
        })
    }

    /// 省电模式：开关逻辑与 EC 的 AP exist 心跳相反。
    /// 开 = 清 AP 心跳（apPresent=false，EC 约 10 分 40 秒空闲后自动熄键盘背光）；
    /// 关 = 置 AP 心跳（apPresent=true，保持键盘背光常亮）。
    private var powerSavingTile: some View {
        rgbControlTile(icon: "leaf.fill", tint: Theme.green,
                       title: "省电模式", subtitle: "",
                       isOn: powerSavingBinding,
                       disabled: !backend.kextLoaded)
    }

    private var powerSaving: Bool { !apPresent }

    private var powerSavingBinding: Binding<Bool> {
        Binding(get: { powerSaving }, set: { on in
            let previous = apPresent
            apPresent = !on
            Task { await setPowerSaving(on, previous: previous) }
        })
    }

    private func setKeyboardLight(_ on: Bool) async {
        if on {
            let r = await backend.post("/api/rgb/apply", [:])
            if r["ok"] as? Bool == true {
                // 存档若是软件动画（霓虹/堆叠/冲击），固件里没有这个效果，
                // 「重放」必须把帧引擎重新起来，否则灯会停在最后画的那一帧。
                syncFromBackend()
                if currentEffect.isSoftwareAnimation, !APEffectEngine.shared.isRunning {
                    APEffectEngine.shared.start(currentEffect,
                                                speed: Int(effectSpeed),
                                                palette: apPaletteRGB(),
                                                brightness: Int(effectBright))
                }
                ToastCenter.shared.show("键盘灯已开启 · 恢复上次灯效")
            } else {
                kbOn = false
                ToastCenter.shared.show("开启失败：\(BackendService.string(r, "error") ?? "未知")")
            }
        } else {
            music.stop()
            // 软件动画（霓虹/堆叠/冲击）是逐帧往键盘推的，不停掉的话
            // 关灯后下一帧又会把灯点亮。
            APEffectEngine.shared.stop()
            let r = await backend.post("/api/rgb", ["mode": "off"])
            if r["ok"] as? Bool == true {
                ToastCenter.shared.show("键盘灯已关闭")
            } else {
                kbOn = true
                ToastCenter.shared.show("关闭失败：\(BackendService.string(r, "error") ?? "未知")")
            }
        }
    }

    /// 统一滑条行：标题 + 滑条 + 数值（无底部说明小字）
    private func sliderRow(title: String, value: Binding<Double>,
                           range: ClosedRange<Double>, tint: Color,
                           display: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.dim)
                Spacer(minLength: 4)
                Text(display)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.txt)
            }
            // 2026-11-15（用户反馈）：`step: 1` 会让 macOS 在滑条下方画刻度小圆点，
            // 去掉 step 改为在绑定 setter 里取整，整数步进不变、小点点消失
            Slider(value: Binding(
                get: { value.wrappedValue },
                set: { value.wrappedValue = $0.rounded() }
            ), in: range)
                .tint(tint)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 调色板（除「逐键自定义」外的灯效）
    private var paletteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 2026-11-14（用户要求）：「恢复 + 应用」直接与「灯效颜色」小标题同排，
            // 右对齐（应用最右）；底部按钮行与说明小字全部删除。
            HStack(alignment: .center, spacing: 8) {
                GroupTitle(text: "灯效颜色", sub: "原厂 ColorBlock · \(paletteDisplayCount) 色")
                Spacer(minLength: 8)
                SecondaryButton(title: "恢复", icon: "arrow.counterclockwise", tint: Theme.amber) {
                    resetPalette()
                }
                applyButton
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                     count: max(1, min(7, paletteDisplayCount))), spacing: 8) {
                ForEach(0..<min(7, paletteDisplayCount), id: \.self) { i in
                    // 2026-11-15（用户反馈）：「槽 1…7」提示小字删除，只留色块
                    SkyPalettePicker(color: $palette[i], swatchWidth: 40, swatchHeight: 22)
                        .onChange(of: palette[i]) { _, _ in effectDirty = true }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .skyMSInnerPanel(radius: Tile.radius)
                }
            }
        }
    }

    /// 恢复当前灯效的默认颜色：单色常亮默认白色，其余恢复原厂 7 色。
    private func resetPalette() {
        var pal = KeyboardCatalog.defaultPalette.map {
            Color(hex: UInt32(($0.0 << 16) | ($0.1 << 8) | $0.2))
        }
        if currentEffect == .single { pal[0] = .white }
        palette = pal
        effectDirty = true
    }

    // MARK: - 逐键投影
    //
    // 2026-10-25：用户拿原厂截图对比后要求「每个键跟我的键盘一模一样」。
    // 原来的 6×21 方格是芯片的灯位矩阵（21 列里只有前 16 列有灯），画出来右边
    // 一大片空的、也看不出哪个格是哪颗键。现在按原厂 KeyMapUS 画真实布局：
    // 每行 16 个网格位，大键按原厂宽度占位，标签就是键帽上的字。
    private var keymapSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                GroupTitle(text: "键盘投影", sub: "US 布局 · 85 键 · 每键对应真实灯位")
                Spacer(minLength: 8)
                // 逐键模式没有调色板行，「应用」放在标题行右端（与灯效颜色行同构）
                applyButton
                if let p = picked {
                    Text("\(Self.layout[p.row][p.idx].label) · " + pickedHex)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(Theme.dim2)
                } else {
                    Text("点键位即用下方颜色点亮")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                }
            }

            // 键盘本体：宽度自适应，键高固定，16 个网格位一行
            GeometryReader { geo in
                let gap: CGFloat = 3
                let unit = max(10, min(34, (geo.size.width - gap * 15) / 16))
                VStack(spacing: gap) {
                    ForEach(0..<Self.layout.count, id: \.self) { r in
                        HStack(spacing: gap) {
                            ForEach(0..<Self.layout[r].count, id: \.self) { i in
                                keyCap(row: r, idx: i, unit: unit)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            .frame(height: 6 * 22 + 5 * 3)

            // 笔刷色 + 快捷填充
            HStack(spacing: 8) {
                Text("颜色").font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                SkyPalettePicker(color: $brush, swatchWidth: 38, swatchHeight: 22)
                    .frame(width: 40, height: 24)
                Text(brush.toHex().uppercased())
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.dim2)
                Divider().frame(height: 16)
                // 原厂 7 色做成快捷笔刷
                ForEach(0..<7, id: \.self) { i in
                    let c = KeyboardCatalog.defaultPalette[i]
                    Button {
                        brush = Color(hex: UInt32((c.0 << 16) | (c.1 << 8) | c.2))
                        if let p = picked { paint(row: p.row, idx: p.idx) }
                    } label: {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(hex: UInt32((c.0 << 16) | (c.1 << 8) | c.2)))
                            .frame(width: 18, height: 18)
                            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Theme.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                SecondaryButton(title: "整行填充", icon: "arrow.right.to.line", tint: Theme.blue) {
                    guard let p = picked else { return }
                    for c in 0..<Self.keyCols { keymap[p.row][c] = brush }
                    effectDirty = true
                }
                .disabled(picked == nil)
                .opacity(picked == nil ? 0.5 : 1)
                SecondaryButton(title: "全部填充", icon: "square.fill", tint: Theme.cyan) {
                    keymap = Array(repeating: Array(repeating: brush, count: Self.keyCols),
                                   count: Self.keyRows)
                    effectDirty = true
                }
                SecondaryButton(title: "清空", icon: "trash", tint: Theme.amber) {
                    keymap = Array(repeating: Array(repeating: Color(hex: 0x000000), count: Self.keyCols),
                                   count: Self.keyRows)
                    effectDirty = true
                }
                Spacer(minLength: 0)
            }

            if !hideCardSubs {
                Text("点键位 → 立刻用当前颜色点亮该键；大键（Shift / Enter / 空格）会一次点亮它全部的灯。"
                     + "布局与原厂键位表一致，空格键两侧的灯位也可以单独上色。")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 一个键帽：宽度 = 占位数 × 单元宽，颜色 = 该键第一颗灯的颜色
    private func keyCap(row: Int, idx: Int, unit: CGFloat) -> some View {
        let def = Self.layout[row][idx]
        let color = keymap[def.leds[0] / Self.keyCols][def.leds[0] % Self.keyCols]
        let isSel = picked == KeyPick(row: row, idx: idx)
        let w = unit * CGFloat(def.span) + 3 * CGFloat(def.span - 1)
        return Button {
            paint(row: row, idx: idx)
        } label: {
            Text(def.label)
                .font(.system(size: def.span > 1 ? 8.5 : 9.5, weight: .medium))
                .foregroundStyle(capTextColor(color))
                .lineLimit(1).minimumScaleFactor(0.55)
                .frame(width: w, height: 22)
                .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(isSel ? Color.white : Theme.line, lineWidth: isSel ? 1.6 : 0.6))
        }
        .buttonStyle(.plain)
        .help("\(def.label) · LED \(def.leds.map(String.init).joined(separator: ","))")
    }

    /// 键帽文字颜色：亮底用黑字、暗底用白字（键没点亮时是纯黑，标签要看得见）
    private func capTextColor(_ c: Color) -> Color {
        let hex = c.toHex()
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return .white.opacity(0.8) }
        let l = (0.299 * Double((v >> 16) & 0xFF) + 0.587 * Double((v >> 8) & 0xFF)
                 + 0.114 * Double(v & 0xFF)) / 255
        return l > 0.55 ? .black.opacity(0.75) : .white.opacity(0.8)
    }

    /// 用笔刷色涂满一个键（大键 = 涂满它的所有灯位）
    private func paint(row: Int, idx: Int) {
        for led in Self.layout[row][idx].leds where led / Self.keyCols < Self.keyRows {
            keymap[led / Self.keyCols][led % Self.keyCols] = brush
        }
        picked = KeyPick(row: row, idx: idx)
        effectDirty = true
    }

    /// 选中键当前的颜色（没有选中就是笔刷色）
    private var pickedHex: String {
        guard let p = picked else { return brush.toHex().uppercased() }
        let led = Self.layout[p.row][p.idx].leds[0]
        return keymap[led / Self.keyCols][led % Self.keyCols].toHex().uppercased()
    }

    /// 速度 / 亮度：只有用户拖动才置脏（程序回读直接赋 @State，不经过 setter）。
    /// 界面速度 1 最慢 … 10 最快，固件 effectSpeed 反序（1 最快），这里按 11 - x 换算。
    private var speedBinding: Binding<Double> {
        Binding(get: { 11 - effectSpeed }, set: { effectSpeed = 11 - $0; effectDirty = true })
    }

    private var brightBinding: Binding<Double> {
        Binding(get: { effectBright }, set: { effectBright = $0; effectDirty = true })
    }

    /// 方向：只有用户拖动才置脏（程序回读直接赋 @State，不走这里）
    private var directionBinding: Binding<Double> {
        Binding(get: { effectDirection }, set: { effectDirection = $0; effectDirty = true })
    }

    /// 点「应用」才真正下发
    /// 当前调色板 → 软件动画用的 RGB 三元组（最多 7 色）。
    /// 霓虹按 7 色循环、堆叠/冲击只取前 3 色，所以给 7 个就够。
    private func apPaletteRGB() -> [[Int]] {
        guard !palette.isEmpty else { return [[255, 0, 0]] }
        let n = max(1, min(7, palette.count))
        return (0..<n).map { i in
            let c = i < palette.count ? palette[i] : palette[0]
            let rgb = c.toHex().toRGB()
            return [rgb.0, rgb.1, rgb.2]
        }
    }

    private func applyEffectConfirmed() async {
        // 音乐律动走另一条路：固件码 0x22 只是编号，芯片不会分析音频，
        // 原厂也是上位机抓音频自己做 FFT（见 MusicEngine.swift 顶部的说明）。
        if currentEffect == .music {
            APEffectEngine.shared.stop()
            await applyMusic()
            return
        }
        music.stop()

        // 【2026-11-11】霓虹 / 堆叠 / 冲击 = 原厂 AP 软件动画，固件没有这三个效果号。
        // 以前当固件码发，芯片不认，三个效果看起来一模一样；现在改成界面侧逐帧算
        // 126 个灯位的颜色、走 matrix 通道（原厂 AP_Effect_Task 同款做法）。
        if currentEffect.isSoftwareAnimation {
            APEffectEngine.shared.stop()
            let colors = apPaletteRGB()
            // 配置照存（重启 / 唤醒后按它重放），但**下发的不是固件效果号**
            let saved: [String: Any] = [
                "mode": "effect", "save": 1, "style": effect,
                "speed": Int(effectSpeed), "brightness": Int(effectBright),
                "direction": 0, "colors": colors,
            ]
            _ = await backend.post("/api/rgb", saved)
            if APEffectEngine.shared.start(currentEffect, speed: Int(effectSpeed),
                                           palette: colors, brightness: Int(effectBright)) {
                effectDirty = false
                locks.lock("effect", 4.0)
                syncFromBackend()
                ToastCenter.shared.show("已应用 · \(effectName(effect)) · 软件动画 \(11 - Int(effectSpeed)) 档 · \(Int(effectBright))%")
            } else {
                showToast("动画启动失败：\(APEffectEngine.shared.lastError ?? "")")
            }
            return
        }
        // 切到任何固件灯效，先把上一轮软件动画停掉，否则它会一直往键盘推帧
        APEffectEngine.shared.stop()

        var body: [String: Any] = ["save": 1, "brightness": Int(effectBright)]
        var summary: String
        if isKeymap {
            // 逐键：6 行 × 21 列的原始 RGB；补偿在 helper 里做
            let rows: [[[Int]]] = keymap.map { row in
                row.map { c in
                    let rgb = c.toHex().toRGB()
                    return [rgb.0, rgb.1, rgb.2]
                }
            }
            body["mode"] = "keymap"
            body["rows"] = rows
            summary = "逐键投影 · \(Self.keyRows)×\(Self.keyCols) · \(Int(effectBright))%"
        } else {
            let n = min(7, paletteSize)
            let colors: [[Int]] = (0..<max(0, n)).map { i in
                let rgb = palette[i].toHex().toRGB()
                return [rgb.0, rgb.1, rgb.2]
            }
            body["mode"] = "effect"
            body["style"] = effect
            body["speed"] = Int(effectSpeed)
            body["direction"] = KeyboardCatalog.supportsDirection(currentEffect) ? Int(effectDirection) : 0
            if !colors.isEmpty { body["colors"] = colors }
            summary = "\(effectName(effect)) · \(n == 0 ? "固件彩色" : "\(n) 色") · \(Int(effectBright))%"
        }
        let r = await backend.post("/api/rgb", body)
        if r["ok"] as? Bool == true {
            effectDirty = false
            // 写完锁 4 秒：芯片回读有 5 秒延迟，锁定窗口内不让轮询把滑条刷回去
            locks.lock("effect", 4.0)
            // 2.8.10：不再回读慢快照 —— 界面上就是刚写下去的值，读回来反而是旧态
            syncFromBackend()
            ToastCenter.shared.show("已应用 · \(summary)")
        } else {
            showToast("灯效失败：\(BackendService.string(r, "error") ?? "")")
        }
    }

    private func effectName(_ key: String) -> String {
        effects.first { $0.0 == key }?.1 ?? key
    }

    /// 音乐律动：先定亮度（helper 会记下来），再开始抓音频，之后每帧发 6×21 逐键颜色
    private func applyMusic() async {
        // 亮度必须先设：helper 进逐键模式时要用它，顺序反了首帧会按默认 75% 亮
        _ = await backend.post("/api/rgb",
                               ["mode": "brightness", "level": Int(effectBright), "remember": false])
        // 先停再起：start() 在运行中会直接返回 true，那样用户「授权后再点一次」等于没点，
        // 旧的 tap 还挂着全零数据。
        music.stop()
        guard music.start() else {
            showToast("音乐律动启动失败：\(music.lastError ?? "未知原因")")
            return
        }
        // 进来先铺一帧纯黑。进逐键模式那一刻芯片还挂着上一帧（或存档灯效），
        // 用户要的是「一开始全黑，只有跟上音乐才从下往上亮柱子」—— 不铺这一帧，
        // 前 40ms 会看到旧画面。
        let blank = [[[Int]]](repeating: [[Int]](repeating: [0, 0, 0], count: RGBProfile.keyCols),
                              count: RGBProfile.keyRows)
        _ = await backend.post("/api/rgb", ["mode": "matrix", "rows": blank, "remember": false])
        effectDirty = false
        locks.lock("effect", 4.0)
        showToast("音乐律动已启动 · 跟随系统输出")
    }

    // MARK: - 海岸灯（先调、再点确定生效）
    //
    // 注意：这里刻意不用 .onChange 去标 lbDirty —— 回读会把硬件当前值写回
    // lbMode，onChange 分不清「用户改的」和「回读改的」，结果一进页面就显示
    // 「有未应用的修改」。改成自定义 Binding：只有用户真正操作时才置脏。
    private var lbModeBinding: Binding<String> {
        Binding(get: { lbMode }, set: { m in
            lbMode = m
            if m != "off" { lbLastMode = m }
            lbDirty = false
            // 2.8.10：模式分段**即时生效**。
            // 之前只改草稿、不写记忆，下一个轮询周期又从记忆把 lbMode 刷回
            // 「多彩轮换」—— 用户看到的就是「点固定色立马跳回去」。
            Task { await applyLightbar(m) }
        })
    }

    private var lbColorBinding: Binding<Color> {
        Binding(get: { lbColor }, set: { c in
            lbColor = c
            lbDirty = true
            // 2026-11-14（用户要求）：选固定色直接下发，不再点「确定生效」。
            // 色板拖动时 onChange 连发，防抖 350ms，停手后才写一次 EC。
            lbColorTask?.cancel()
            lbColorTask = Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                await applyLightbar(nil)
            }
        })
    }

    /// 海岸灯总开关（2.8.8 用户要求）：关 = CTRL_OFF，开 = 回到上次的轮换/固定色
    private var lbOnBinding: Binding<Bool> {
        Binding(get: { lbMode != "off" }, set: { on in
            lbMode = on ? lbLastMode : "off"
            lbDirty = true
            // 开关是即时动作，点了就写（不等「确定生效」）
            Task { await applyLightbar(nil) }
        })
    }

    /// 睡眠展示开关：接电源睡眠时灯带亮。改完立刻下发。
    /// 2026-11-14 修 bug：原来走 applyLightbar(nil)，toast 弹的是「已切换到多彩轮换」
    /// —— 提示驴唇不对马嘴；现在用 toastOverride 指定睡眠展示自己的提示。
    private var lbBreathingBinding: Binding<Bool> {
        Binding(get: { lbBreathing }, set: { v in
            lbBreathing = v
            UIControlPrefs.set(UIControlPrefs.K.lightbarBreathing, v)
            Task { await applyLightbar(nil, toastOverride: "睡眠展示已\(v ? "开启" : "关闭")") }
        })
    }

    private var lightbarCard: some View {
        Card(title: "海岸灯", icon: "light.max", tint: Theme.amber, contentPadding: 12, trailing: {
            Chip(text: lbMode == "off" ? "已关闭" : (lbMode == "static" ? "固定色" : "多彩轮换"),
                 color: lbMode == "off" ? Theme.dim2 : Theme.amber)
        }) {
            // 2.8.12：kext 真没装才整块置灰；「EC 本次读失败」只提示，控件照旧能点
            // （写路径与读路径是分开的，读失败往往只是邮箱被采样器占着）。
            if lightbarReason == "kext" {
                KextRequiredHint(text: "海岸灯要读写 EC，需要 SkyCCEC.kext")
            } else if lightbarReason == "read" {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 10.5))
                    Text(store.lightbar["note"] as? String ?? "EC 读取失败")
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.amber)
            }
            Group {
                rgbControlTile(icon: "light.max", tint: Theme.amber,
                               title: "启用海岸灯", subtitle: "",
                               isOn: lbOnBinding)
                Divider().overlay(Theme.line)
                HStack(spacing: 8) {
                    rgbChoiceTile(title: "多彩轮换", subtitle: "自动循环灯光", icon: "rainbow",
                                  tint: Theme.amber, selected: lbMode == "cycle") {
                        lbModeBinding.wrappedValue = "cycle"
                    }
                    rgbChoiceTile(title: "固定色", subtitle: "常亮单色", icon: "eyedropper",
                                  tint: Theme.blue, selected: lbMode == "static") {
                        lbModeBinding.wrappedValue = "static"
                    }
                }
                if lbMode == "static" {
                    HStack(spacing: 10) {
                        SkyPalettePicker(color: lbColorBinding, swatchWidth: 42, swatchHeight: 24)
                            .frame(width: 44, height: 28)
                        Text("颜色").font(.system(size: 12)).foregroundStyle(Theme.dim)
                        Spacer(minLength: 4)
                        Text(lbColor.toHex().uppercased())
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.dim)
                    }
                }
                Divider().overlay(Theme.line)
                rgbControlTile(icon: "moon.zzz.fill", tint: Theme.purple,
                               title: "睡眠展示",
                               subtitle: "接入电源睡眠时灯带展现灯效（电池下固件不亮）",
                               isOn: lbBreathingBinding, disabled: lbMode == "off")
                    .opacity(lbMode == "off" ? 0.45 : 1)
                // 2026-11-14（用户要求）：「确定生效」按钮删除 —— 模式分段与固定色
                // 都已即时/防抖下发，不再需要手动确认。
            }
            .kextGated(lightbarReason != "kext")
        }
    }

    private func applyLightbar(_ mode: String?, toastOverride: String? = nil) async {
        let m = mode ?? lbMode
        var body: [String: Any] = ["ctrl": m]
        // 只有固定色才下发颜色；轮换/关闭不碰 RGB 寄存器，用户上次挑的色会被保留
        if m == "static" {
            body["hex"] = lbColor.toHex()
        }
        // 睡眠展示（0x748 bit3）：只有开灯时才下发，关灯时固件要求无条件置 1
        if m != "off" { body["breathing"] = lbBreathing }
        // 先记软件记忆（界面立刻以记忆为准），再写 EC
        UIControlPrefs.set(UIControlPrefs.K.lightbarMode, m)
        if m == "static" { UIControlPrefs.set(UIControlPrefs.K.lightbarHex, lbColor.toHex()) }
        let r = await backend.post("/api/lightbar", body)
        if r["ok"] as? Bool == true {
            let name: String
            switch m {
            case "cycle": name = "多彩轮换"
            case "static": name = "固定色"
            default: name = "关闭海岸灯"
            }
            lbDirty = false
            if m != "off" { lbLastMode = m }
            showToast(toastOverride ?? "已切换到\(name)")
        } else {
            showToast("海岸灯失败：\(BackendService.string(r, "error") ?? "未知")")
        }
    }

    // MARK: - 灯效通用卡已删除（2026-11-14 用户要求）：
    //  「恢复上次 / 关闭键盘灯」并进「键盘灯」总开关；「清除记忆」随卡移除。

    // MARK: - 省电模式（原 AP 心跳开关，逻辑反转）
    //
    // EC 0x741 bit0 是「AP exist / 控制中心在线」标志：置 1 时 ITE 8291 键盘固件
    // 的「十分钟没人管就熄灯」策略被关掉；清 0 就恢复该策略。
    // 界面上的「省电模式」与它相反：开 = 清 0（允许自动熄灯），关 = 置 1（保持常亮）。

    /// 读 EC 真实状态。失败就保持界面现值，不弹提示 —— 进页那一下偶发超时很正常。
    private func refreshAPBeat() async {
        guard let d = try? await backend.getJSON("/api/apbeat") as? [String: Any],
              let on = d["ap_present"] as? Bool else { return }
        await MainActor.run { apPresent = on }
    }

    /// 写 0x741 bit0。`on` 是界面上的省电模式状态，真实写入值取反。
    /// 后端返回的是写后回读的真实 AP 值，以它为准，不信本地假设。
    private func setPowerSaving(_ on: Bool, previous: Bool) async {
        let r = await backend.post("/api/fan", ["ap_present": !on])
        if r["ok"] as? Bool == true {
            if let now = r["ap_present"] as? Bool {
                await MainActor.run { apPresent = now }
            }
            showToast(on ? "省电模式已开启" : "省电模式已关闭")
        } else {
            await MainActor.run { apPresent = previous }   // 没写进去就把界面退回去
            showToast("省电模式切换失败：\(BackendService.string(r, "error") ?? "未知")")
        }
    }

    // MARK: - 设备信息（把版面填满的东西必须是真的有用）
    private var deviceCard: some View {
        let info = BackendService.dict(store.rgb, "info")
        let fw = BackendService.dict(store.rgb, "firmware")
        let fwBytes = (fw?["version_bytes"] as? [Any])?.map { "\($0)" }.joined(separator: ".") ?? "—"
        let items: [(String, String, String)] = [
            ("产品", BackendService.string(info, "product") ?? "—", "shippingbox.fill"),
            ("厂商 / 产品 ID", "\(BackendService.string(info, "vendor_id") ?? "—") / \(BackendService.string(info, "product_id") ?? "—")", "number"),
            ("Usage Page", BackendService.string(info, "usage_page") ?? "—", "doc.text.fill"),
            ("Feature 报文", "\(info?["feature_report_size"].map { "\($0)" } ?? "—") 字节", "rectangle.3.group.fill"),
            ("固件版本", fwBytes, "cpu"),
            ("存档", BackendService.string(store.rgb, "profile_path")?.split(separator: "/").last.map(String.init) ?? "—", "externaldrive.fill"),
        ]
        return Card(title: "键盘设备", icon: "keyboard.badge.ellipsis", tint: Theme.cyan, contentPadding: 12, trailing: {
            Chip(text: "ITE 8291 · 048D", color: Theme.cyan)
        }) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3),
                      alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, kv in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: kv.2)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Theme.cyan)
                            Text(kv.0).font(.system(size: 10)).foregroundStyle(Theme.dim2).lineLimit(1)
                        }
                        Text(kv.1)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.txt)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .topLeading)
                    .skyMSInnerPanel(radius: Tile.radius)
                }
            }
            if !hideCardSubs {
                Text("★ 亮度按百分比显示：芯片真实量程因固件而异（QC71 fw19.x 是 0…50，X15 fw22.x 是 0…100），"
                     + "写入时按比例换算，所以 100% 在两种键盘上都是最亮。")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    // MARK: - 回读（只读，绝不触发写硬件）
    private func syncFromBackend() {
        guard rgbAvailable else { return }

        let profile = BackendService.dict(store.rgb, "profile")
        let state = BackendService.dict(store.rgb, "state")
        let profMode = BackendService.string(profile, "mode") ?? ""

        // 刚写完的 4 秒内一律不回读灯效（芯片 feature 缓冲刷新有延迟，
        // 这时候读到的还是上一笔的调色板报文，会把滑条刷成 0%）。
        // 只跳过「灯效草稿」这一段，海岸灯照常回读。
        // 音乐律动运行中也不回读：它不下发灯效、只刷行数据，回读会把选择刷回去。
        // 软件动画运行中也不回读：它是逐帧推 matrix，芯片 feature 里没有对应
        // 效果号，回读只会把界面刷回存档值（和正在跑的画面不一致）。
        if !effectDirty, !locks.locked("effect"), !music.running, !APEffectEngine.shared.isRunning {
            if profMode == "keymap" {
                effect = KeyboardCatalog.key(for: .userMode)
                if let rows = profile?["rows"] {
                    keymap = Self.decodeKeymap(rows)
                }
            } else if profMode == "effect" {
                if let s = BackendService.string(profile, "style") { effect = s }
            }
            if let v = BackendService.int(profile, "speed") { effectSpeed = Double(v) }

            // 亮度：**优先存档值**（那就是我们真正写进芯片的值）。
            // 只有芯片明确回了一份 0x08 报文（brightness_valid）才采信 HID 回读。
            let valid = BackendService.bool(state, "brightness_valid") ?? false
            if valid, let pct = BackendService.int(state, "brightness_pct") {
                effectBright = Double(pct)
            } else if let v = BackendService.int(profile, "brightness") {
                effectBright = Double(v <= 4 ? v * 25 : v)   // 老存档 1…4 等级 → 25/50/75/100
            }

            // 0 = 无方向（老存档），归一到原厂默认「右」
            if let v = BackendService.int(profile, "direction"), (1...4).contains(v) {
                effectDirection = Double(v)
            }
            if let cs = BackendService.array(profile, "colors") as? [[Any]], !cs.isEmpty {
                var newPal: [Color] = palette
                for (i, c) in cs.prefix(7).enumerated() {
                    let r = c.count > 0 ? (c[0] as? Int ?? 0) : 0
                    let g = c.count > 1 ? (c[1] as? Int ?? 0) : 0
                    let b = c.count > 2 ? (c[2] as? Int ?? 0) : 0
                    newPal[i] = Color(hex: UInt32((r << 16) | (g << 8) | b))
                }
                palette = newPal
            }
        }

        // 海岸灯：模式与颜色都以软件记忆为准（EC 只在首次播种时读过一次）
        // 海岸灯：模式与颜色都以软件记忆为准（EC 只在首次播种时读过一次）。
        // 有未应用的改色草稿（lbDirty）时不要回写，否则取色器会被记忆值拽回去。
        UIControlPrefs.seedLightbarIfNeeded(store.lightbar)
        if !lbDirty {
            if let m = UIControlPrefs.string(UIControlPrefs.K.lightbarMode) {
                lbMode = m
                if m != "off" { lbLastMode = m }
            }
            if let hex = UIControlPrefs.string(UIControlPrefs.K.lightbarHex), hex.count == 6 {
                lbColor = Color(hex: UInt32(hex, radix: 16) ?? 0)
            }
            // 睡眠展示：优先软件记忆，没有就用刚播种的 EC 真值
            if let b = UIControlPrefs.bool(UIControlPrefs.K.lightbarBreathing) {
                lbBreathing = b
            } else if let b = store.lightbar["breathing"] as? Bool {
                lbBreathing = b
            }
        }

        // 键盘灯总开关以芯片真实状态为准（state.off 由 getState 里 0x88 现场查询判定）；
        // 用户刚拨动过（4s 锁内）不回读，避免旧快照把开关顶回去。
        if !locks.locked("kbOn"), let off = BackendService.dict(store.rgb, "state")?["off"] as? Bool {
            kbOn = !off
        }
        // AP 心跳真值镜像（EC 0x741 bit0）
        if let ap = store.rgb["ap_present"] as? Bool { apPresent = ap }

        // 2026-11-14（首帧记忆）：把刚采用的草稿抄进 UserDefaults 镜像，
        // 下次进页 init() 同步读出来，首帧即上次选择，不再「默认值起步再跳」。
        mirrorDraft()
    }

    /// 当前草稿 → UserDefaults 镜像（调色板 7×6 位 hex、逐键矩阵 126×6 位 hex）
    private func mirrorDraft() {
        UIControlPrefs.set(UIControlPrefs.K.rgbEffect, effect)
        UIControlPrefs.set(UIControlPrefs.K.rgbSpeed, Int(effectSpeed))
        UIControlPrefs.set(UIControlPrefs.K.rgbBright, Int(effectBright))
        UIControlPrefs.set(UIControlPrefs.K.rgbDirection, Int(effectDirection))
        UIControlPrefs.set(UIControlPrefs.K.rgbPalette,
                           palette.prefix(7).map { $0.toHex().lowercased() }.joined())
        UIControlPrefs.set(UIControlPrefs.K.rgbKeymap,
                           keymap.flatMap { $0 }.map { $0.toHex().lowercased() }.joined())
        UIControlPrefs.set(UIControlPrefs.K.rgbKbOn, kbOn)
        UIControlPrefs.set(UIControlPrefs.K.apbeat, apPresent)
    }

    /// 存档里的 rows → 界面用的 6×21 Color 矩阵
    private static func decodeKeymap(_ raw: Any) -> [[Color]] {
        let normalized = RGBProfile.normalizeKeymap(raw)
        return normalized.map { row in
            row.map { c in Color(hex: UInt32((c[0] << 16) | (c[1] << 8) | c[2])) }
        }
    }

    private func showToast(_ s: String) {
        ToastCenter.shared.show(s)
    }
}

private extension String {
    func toRGB() -> (Int, Int, Int) {
        var hex = self
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return (0, 0, 0) }
        return (Int((v >> 16) & 0xFF), Int((v >> 8) & 0xFF), Int(v & 0xFF))
    }
}
