import SwiftUI
import AppKit

/// 控制页：显卡路由 / 散热模式 / 系统功耗设置 / 系统调整 / 充电阈值 / 防休眠
///
/// 【术语映射（用户明确指定，别改）】
///   · 本页「散热模式」= 原厂 Windows 控制台的「散热模式」（EC 0x7AB 低半字节，性能/标准/安静）
///   · 本页「系统功耗设置」= 原厂同名项（EC 0x7AB 高半字节，高性能/平衡/节能）
///   · 本页「系统调整」= 原厂 FastSwitch 页那几个开关
///
/// 【2.8.3 用户要求】
///   · 删掉「显示屏性能」（macOS 没有显示驱动通路，留着只是假开关）
///   · 删掉屏幕亮度卡与输出音量卡（系统自带控件更顺手，本页不再重复）
///   · 删掉「其他 EC 位 · 非原厂实验能力」整卡
///   · 系统功耗三按钮去掉图标，只留文字
///   · 海岸灯整卡搬到灯效页
///   · 重新排版，卡片填满，不留大片空白
///
/// 【硬性约束：点进标签页只读不写】
///   本页所有写硬件的动作必须由用户真实操作产生。程序化回读一律直接改 @State，
///   绝不走 onChange —— 否则「回读把 thermal 从 2 改成 1」会被当成用户点了
///   「性能」，进页面就凭空写一次 EC。分段的 selection 全部换成自定义 Binding。
struct ControlView: View {
    @EnvironmentObject var backend: BackendService
    @Environment(MonitorStore.self) var store

    // 散热模式：1 性能 / 2 标准 / 3 安静（EC 0x7AB 低半字节）
    @State private var thermal: String = "2"
    // 基准模式（文档 §3.3；EC 侧投影 = 0x751=0x40 风扇全速）
    @State private var benchmark = false
    // 系统功耗设置：0x11 / 0x22 / 0x33（EC 0x7AB 高半字节）
    @State private var perfIndex: Int = 0x11

    @State private var chargeThreshold: Double = 80

    // 显卡路由（2026-11-05 引入）：2026-11-07 曾搬去「设置 → 外观与通用」，
    // 2026-11-14 并入「设置 → 系统调整」尾部；**2026-11-17（用户要求）拆回本页**，
    // 独立成卡放在「散热模式」上方。段内自带 @State（见 GpuRouteCard.swift），
    // 本页只负责外壳与位置，不持有它的状态。

    // 禁用被动散热模式（留在本页「散热模式」卡内；3.0.4.5 「系统调整」卡已迁设置页）
    @State private var passiveCoolingDisabled = false

    // 风扇手动档位 / 温控曲线（原实验性页迁入，用户要求去掉实验性页）
    @State private var fanMode: String = "normal"
    @State private var fanLevel: Double = 0
    /// 手动档位滑条是草稿：拖完必须点「确定应用」才写 EC
    @State private var levelDirty = false

    // 关闭 AWDL 的立即生效状态：true 时无线连续互通相机整段置灰禁用
    @State private var awdlLiveOff = false

    // 设备树里没有 NVIDIA 显卡时，显卡路由卡整卡置灰并覆盖提示
    @State private var nvidiaGate: NvidiaGateState = .ready
    // NVIDIA 设置「开机默认 → 混合输出」非关闭时，画面默认已由 NVIDIA 接管，显卡路由无需启用
    @State private var hybridBootLevel: Int = 0

    // 交互锁：2.8.8 起界面以「软件记忆」为准，不再需要锁窗口防回读覆盖

    /// 2.8.9：卡片说明/副标题默认隐藏（实验性页放行）
    @Environment(\.hideCardSubs) private var hideCardSubs

    private var kextOK: Bool { backend.kextLoaded }
    /// NUC X15 没有 QC71 的功耗/散热双半字节，只有 NUC Studio 的 Quiet/Balanced/Performance 三档。
    private var isNucX15: Bool { PlatformSupport.isX15 }
    /// X15 全系（KC / LAPAC）都走 INOU selector 7；具体功能差异在 EC 层按机型分流。
    private var x15Writable: Bool { FanControl.x15WriteSupported() }
    private var isNucX15Arc: Bool { PlatformSupport.isX15Arc }
    /// 快照读回来了没有 —— 没读回来之前不显示「标准 / 高性能」这类可能骗人的高亮
    private var synced: Bool { !store.fan.isEmpty }

    // 2026-11-14（用户要求，首帧记忆）：所有状态初始值在构造时同步读软件记忆，
    // 首帧即上次选择；EC 异步回读后如果对不上，再可见校正（用户允许）。
    // 之前是默认值起步 → 异步回读再「跳」到真位置，观感就是页面先停在默认。
    init() {
        _thermal = State(initialValue: UIControlPrefs.string(UIControlPrefs.K.thermal) ?? "2")
        _benchmark = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.benchmark) ?? false)
        _perfIndex = State(initialValue: UIControlPrefs.int(UIControlPrefs.K.perfIndex) ?? 0x11)
        _chargeThreshold = State(initialValue: Double(UIControlPrefs.int(UIControlPrefs.K.charge) ?? 80))
        _passiveCoolingDisabled = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.passiveCooling) ?? false)
        var initialFanMode = UIControlPrefs.string(UIControlPrefs.K.fanMode) ?? "normal"
        if PlatformSupport.isX15 && initialFanMode == "custom" { initialFanMode = "normal" }
        _fanMode = State(initialValue: initialFanMode)
        _fanLevel = State(initialValue: Double(UIControlPrefs.int(UIControlPrefs.K.fanLevel) ?? 0))
    }

    var body: some View {
        // 3.0.4.5（用户要求）版式：散热模式｜手动档位/温控曲线｜电池充电阈值，通栏单列。
        // （风扇转速卡在「概览」页；「系统调整」卡在「设置」页。）
        // 3.0.7（2026-11-17 用户要求）：显卡路由卡从设置页拆回本页，置顶于散热模式之上。
        PageScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !kextOK { KextBanner() }
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                quickSwitchCard
                ControlAudioEnhanceSection()
                // 无线连续互通相机与显卡白名单合并到同一行；X15 Arc 无 NVIDIA 卡时只留相机卡。
                EqualHeightHStack(spacing: 10) {
                    continuityCard
                    if !isNucX15Arc { gpuCard }
                }
                thermalCard
                    .platformScoped()
                fanManualCard
                    .platformScoped()
                chargeCard
                    .platformScoped()
            }
            .padding(16)
        }
        .pageToolbarHeader(title: "设备控制",
                           sub: isNucX15Arc
                                ? "设备开关 / 连续互通相机 / 散热 / 功耗 / 充电阈值 · 硬件真实回读"
                                : "设备开关 / 连续互通相机 / 显卡路由 / 散热 / 功耗 / 充电阈值 · 硬件真实回读",
                           icon: "slider.horizontal.3") {
            HStack(spacing: 6) {
                if PlatformSupport.isUnsupported {
                    StatusPill(text: "当前机型暂未适配", color: Theme.amber, dot: true)
                } else if !synced {
                    Text("读取中…").font(.system(size: 11)).foregroundStyle(Theme.dim2)
                } else {
                    StatusPill(text: thermalLabel, color: Theme.amber, dot: true)
                    StatusPill(text: powerLabel, color: Theme.blue, dot: true)
                    if benchmark { StatusPill(text: "基准模式", color: Theme.amber, dot: true) }
                }
            }
        }

        .onAppear {
            nvidiaGate = NvidiaGate.state()
            Task { await refreshHybridBoot() }
            guard PlatformSupport.isSupported else { return }
            // 3.0.4.5：风扇卡已迁去「概览」页，实时转速租约随之搬走，本页不再声明。
            // 2.8.15（用户要求）：进控制页**读一次**当前设置（只这一次，不轮询）。
            // /api/fan/refresh 读模式组 + 开关组 + 充电阈值，不续转速采样租约。
            // 读完把真值合进 store.fan，再 syncFromBackend 让 UI 对齐硬件真值。
            Task {
                if let fresh = try? await backend.getJSON("/api/fan/refresh") as? [String: Any],
                   !fresh.isEmpty {
                    store.applyFanRefresh(fresh)
                }
                syncFromBackend()
            }
        }
        .onChange(of: store.fanRevision) { _, _ in
            syncFromBackend()
        }
        .toastOverlay()
    }

    // MARK: - 从后端回读同步本地状态
    //
    // 2.8.8（用户要求）：**EC 只在启动初始化阶段读一次**，之后界面所有值都来自
    // 软件记忆（UIControlPrefs），不再每轮跟硬件对账。
    // 之前「点完 1 秒后被回读刷回去」的观感就是每轮读 EC 造成的；EC 里这些字节
    // 本来就是持久项，软件自己留一份权威副本更稳。
    private func syncFromBackend() {
        guard !store.fan.isEmpty else { return }
        // 本次启动的第一次有效快照：EC → 记忆（只此一次）
        UIControlPrefs.seedIfNeeded(store.fan)
        // 3.0.2.1（用户要求）：启动时**只读不应用** —— 把 EC 真值抄进记忆，
        // 一个字节都不往 EC 写。旧版这里拿记忆值去覆盖 EC，会把别处改过的设置
        // 强行改回去，已废弃。只跑一次。
        // 必须放在下面「从记忆渲染界面」之前，否则首帧显示的是旧记忆值。
        UIControlPrefs.adoptHardwareIfNeeded(store.fan)

        // 2.8.11（用户要求）：**散热模式 / 系统功耗设置这两项不走记忆，直接读 EC**。
        //   原厂逻辑是「动功耗 → 散热档跟着走；只动散热 → 功耗档不动」，
        //   两组是同一个字节 0x7AB 的高低半字节，必须显示硬件真值才不会错位。
        if let t = BackendService.int(store.fan, "thermal_level"), (1...3).contains(t) {
            thermal = String(t)
            // EC 真值同步写回记忆：下次进页 init() 的首帧就是它（记忆与 EC 保持新鲜）
            UIControlPrefs.set(UIControlPrefs.K.thermal, String(t))
        }
        if let mi = BackendService.int(store.fan, "modeindex"), [0x11, 0x22, 0x33].contains(mi) {
            perfIndex = mi
            UIControlPrefs.set(UIControlPrefs.K.perfIndex, mi)
        }
        // 其余开关仍以记忆为准
        if let b = UIControlPrefs.bool(UIControlPrefs.K.benchmark) { benchmark = b }
        if let ch = UIControlPrefs.int(UIControlPrefs.K.charge) { chargeThreshold = Double(ch) }
        // 风扇手动档位（原实验性页迁入）：记忆为准，草稿没确认前不打回滑条
        if let m = UIControlPrefs.string(UIControlPrefs.K.fanMode) {
            fanMode = (isNucX15 && m == "custom") ? "normal" : m
        }
        if !levelDirty, let lv = UIControlPrefs.int(UIControlPrefs.K.fanLevel) {
            fanLevel = Double(lv)
        }
    }

    private func showToast(_ s: String) {
        ToastCenter.shared.show(s)
    }

    // MARK: - 设备开关（2026-12-27：关闭 AWDL + 音频增强 并列）
    private var quickSwitchCard: some View {
        Card(title: "设备开关", icon: "switch.2",
             tint: Theme.blue, contentPadding: 12) {
            DeviceSwitchRow(awdlLiveOff: $awdlLiveOff)
        }
    }

    // MARK: - 无线连续互通相机（2026-12-06 引入，置于显卡路由卡上方 —— 用户指定位置）
    //
    // 解锁组件钉死注入 ContinuityCaptureAgent（改 Agent 的 LaunchAgent plist，
    // 不占显卡路由的全局注入通道），App 侧 osascript 提权，不走 XPC。
    // 逻辑见 ContinuityCamera.swift，段内状态见 ContinuityCameraCard.swift。
    // 关闭 AWDL 开启时整段置灰禁用，不显示额外提示文字。
    private var continuityCard: some View {
        Card(title: "无线连续互通相机", icon: "video.badge.waveform",
             tint: Theme.cyan, contentPadding: 12) {
            ContinuityCameraSection(disabled: awdlLiveOff)
        }
    }

    // MARK: - 显卡路由（2026-11-17 从设置页拆回本页，置于散热模式上方）
    //
    // 只套 Card 外壳，段内自带头部说明与 /api/gpu 回读逻辑（GpuRouteCard.swift）。
    // 这张卡不碰 EC，所以**不做 kextGated 置灰** —— kext 没装时它照样可用。
    private var gpuCard: some View {
        let blockedByHybrid = hybridBootLevel > 0 && !nvidiaGate.isNoHardware
        return ZStack {
            Card(title: "显卡 · 独显白名单", icon: "display",
                 tint: Theme.purple, contentPadding: 12) {
                GpuRouteSection()
            }
            .disabled(nvidiaGate.isNoHardware || blockedByHybrid)
            .opacity((nvidiaGate.isNoHardware || blockedByHybrid) ? 0.42 : 1)

            if nvidiaGate.isNoHardware {
                NvidiaGateOverlay(state: nvidiaGate, compact: true)
                    .frame(maxWidth: 300)
                    .padding(10)
            } else if blockedByHybrid {
                hybridRouteOverlay
                    .frame(maxWidth: 310)
                    .padding(10)
            }
        }
    }

    private var hybridLevelLabel: String {
        switch hybridBootLevel {
        case 1: return "L1 · 复制"
        case 2: return "L2 · 导入"
        case 3: return "L3 · 自有缓冲"
        case 4: return "L4 · 准独显直连"
        default: return "L\(hybridBootLevel)"
        }
    }

    /// 开机默认混合输出非关闭时的显卡路由置灰说明。
    private var hybridRouteOverlay: some View {
        VStack(spacing: 6) {
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.purple)
            Text("混合输出已启用，无需显卡路由")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.txt)
                .multilineTextAlignment(.center)
            Text("当前「\(hybridLevelLabel)」，NVIDIA 已接管画面")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.dim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 2)
    }

    private func refreshHybridBoot() async {
        guard let d = try? await backend.getJSON("/api/driver") as? [String: Any],
              let boot = d["boot"] as? [String: Any],
              let flags = boot["flags"] as? [String: Any] else { return }
        hybridBootLevel = (flags["hybrid_level"] as? Int) ?? 0
    }

    // MARK: - 散热模式（= 原厂「散热模式」，EC 0x7AB 低半字节）
    //
    // 两者共用同一个字节 0x7AB：高半字节 = 功耗档，低半字节 = 散热档。
    // 原厂点「系统功耗设置」是「功耗 + 散热两组一起写」，单独切散热时只有低半字节变。
    /// X15 三档副标题：LAPAC 不写 GPU PL，只显示 CPU PL；
    /// KC 按实际检测到的 3070 / 3060 显示对应 GPU 瓦数（3060 DB 15W，3070 DB 20W）。
    private func x15ModeSubtitle(_ level: Int, iconText: String) -> String {
        guard !isNucX15Arc, let p = X15EC.profile(level: level) else { return iconText }
        return "GPU \(p.gpuPowerWatts)W · PL \(p.pl1)/\(p.pl2)W"
    }

    private var thermalCard: some View {
        Card(title: "散热模式", icon: "thermometer.medium", tint: Theme.amber,
             contentPadding: 12, trailing: {
            if synced { StatusPill(text: thermalLabel, color: Theme.amber, dot: true) }
        }) {
            // 2.8.12（用户要求）：kext 未检测到时**禁用置灰**，不再把控件整块换掉。
            // 置灰靠 .kextGated（disabled 会传染给所有子控件），顶部给「立即安装」。
            if !kextOK { KextRequiredHint() }

            if isNucX15 {
                // NUC X15：官方 Performance Tuning 分独立的 Fan Mode（散热档位）
                // 与 Power Mode（系统功耗设置），分别走 thermal / modeindex。
                Group {
                    // 散热档位与系统功耗设置并排同一行
                    EqualHeightHStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 8) {
                            GroupTitle(text: "散热档位",
                                       sub: "Fan Mode · Performance / Standard / Quiet")
                            HStack(spacing: 8) {
                                modeTile(title: "性能", subtitle: "风扇优先性能",
                                         icon: "bolt.fill", tint: Theme.amber, selected: thermal == "1") {
                                    thermalBinding.wrappedValue = "1"
                                }
                                modeTile(title: "标准", subtitle: "默认风扇策略",
                                         icon: "gauge.with.dots.needle.50percent", tint: Theme.blue, selected: thermal == "2") {
                                    thermalBinding.wrappedValue = "2"
                                }
                                modeTile(title: "安静", subtitle: "优先降低噪音",
                                         icon: "moon.fill", tint: Theme.purple, selected: thermal == "3") {
                                    thermalBinding.wrappedValue = "3"
                                }
                            }
                            .disabled(benchmark)
                            .opacity(benchmark ? 0.5 : 1)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            GroupTitle(text: "系统功耗设置",
                                       sub: isNucX15Arc
                                         ? "Power Mode · Performance / Balanced / Battery Saver（LAPAC：CPU PL，不写 NVIDIA TGP）"
                                         : "Power Mode · Performance / Balanced / Battery Saver")
                            HStack(spacing: 8) {
                                modeTile(title: "性能",
                                         subtitle: x15ModeSubtitle(1, iconText: "CPU PL 65/90W"),
                                         icon: "speedometer", tint: Theme.amber, selected: perfIndex == 0x11) {
                                    selectPerf(0x11)
                                }
                                modeTile(title: "平衡",
                                         subtitle: x15ModeSubtitle(2, iconText: "CPU PL 45/65W"),
                                         icon: "equal.circle.fill", tint: Theme.blue, selected: perfIndex == 0x22) {
                                    selectPerf(0x22)
                                }
                                modeTile(title: "节能",
                                         subtitle: x15ModeSubtitle(3, iconText: "CPU PL 30/60W"),
                                         icon: "leaf.fill", tint: Theme.green, selected: perfIndex == 0x33) {
                                    selectPerf(0x33)
                                }
                            }
                            .disabled(benchmark)
                            .opacity(benchmark ? 0.5 : 1)
                        }
                    }

                    Divider().overlay(Theme.line).padding(.top, 2)

                    EqualHeightHStack(spacing: 10) {
                        controlSwitchTile(icon: "thermometer.snowflake", title: "禁用被动散热模式",
                                          subtitle: "EC 0x7A3 bit6，NUC Studio Passive Cooling 开关",
                                          tint: Theme.blue, isOn: passiveCoolingBinding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .disabled(benchmark)
                            .opacity(benchmark ? 0.45 : 1)
                        controlSwitchTile(icon: "bolt.fill", title: "启用基准模式",
                                          subtitle: "NUC Studio Benchmark 预设：Fan Boost + PL1 100W / PL2 110W",
                                          tint: Theme.amber, isOn: benchmarkBinding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, 2)
                }
                .kextGated(kextOK)
            } else {
                Group {
                    // 散热档位与系统功耗设置并排同一行
                    EqualHeightHStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 8) {
                            GroupTitle(text: "散热档位", sub: "EC 0x7AB 低半字节")
                            HStack(spacing: 8) {
                                modeTile(title: "性能", subtitle: "释放最大性能", icon: "bolt.fill",
                                         tint: Theme.amber, selected: thermal == "1") {
                                    thermalBinding.wrappedValue = "1"
                                }
                                modeTile(title: "标准", subtitle: "均衡风扇策略", icon: "gauge.with.dots.needle.50percent",
                                         tint: Theme.blue, selected: thermal == "2") {
                                    thermalBinding.wrappedValue = "2"
                                }
                                modeTile(title: "安静", subtitle: "优先降低噪音", icon: "moon.fill",
                                         tint: Theme.purple, selected: thermal == "3") {
                                    thermalBinding.wrappedValue = "3"
                                }
                            }
                            .disabled(benchmark)
                            .opacity(benchmark ? 0.5 : 1)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            GroupTitle(text: "系统功耗设置", sub: "FAN_MODE_INDEX 0x11 / 0x22 / 0x33")
                            HStack(spacing: 8) {
                                modeTile(title: "性能", subtitle: "性能优先", icon: "speedometer",
                                         tint: Theme.amber, selected: perfIndex == 0x11) {
                                    selectPerf(0x11)
                                }
                                modeTile(title: "平衡", subtitle: "默认档位", icon: "equal.circle.fill",
                                         tint: Theme.blue, selected: perfIndex == 0x22) {
                                    selectPerf(0x22)
                                }
                                modeTile(title: "节能", subtitle: "延长续航", icon: "leaf.fill",
                                         tint: Theme.green, selected: perfIndex == 0x33) {
                                    selectPerf(0x33)
                                }
                            }
                            .disabled(benchmark)
                            .opacity(benchmark ? 0.5 : 1)
                        }
                    }

                    Divider().overlay(Theme.line).padding(.top, 2)

                    EqualHeightHStack(spacing: 10) {
                        controlSwitchTile(icon: "thermometer.snowflake", title: "禁用被动散热模式",
                                          subtitle: "EC 0x7A3 bit6，BIOS 持久设置项（三次实测双向确认）",
                                          tint: Theme.blue, isOn: passiveCoolingBinding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .disabled(benchmark)
                            .opacity(benchmark ? 0.45 : 1)
                        controlSwitchTile(icon: "bolt.fill", title: "启用基准模式",
                                          subtitle: "0x751=0x40 风扇全速，实测 5600 RPM；开启期间上面的散热档与功耗档会被接管",
                                          tint: Theme.amber, isOn: benchmarkBinding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, 2)
                }
                .kextGated(kextOK)
            }
        }
    }

    /// 三档选择磁贴：图标 + 标题 + 一句说明，选中态用档位色描边与浅底。
    private func modeTile(title: String, subtitle: String, icon: String,
                          tint: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                IconGlyph(icon: icon, tint: tint, size: 24, strength: 0.20, inactive: !selected)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.txt)
                        .lineLimit(1)
                    if !hideCardSubs {
                        Text(subtitle)
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            .tileShell(h: 9, v: 7)
            .background(
                RoundedRectangle(cornerRadius: Tile.radius, style: .continuous)
                    .fill(selected ? tint.opacity(0.10) : .clear)
            )
            .overlay(RoundedRectangle(cornerRadius: Tile.radius, style: .continuous)
                .strokeBorder(selected ? tint.opacity(0.55) : .clear, lineWidth: 0.8))
            .contentShape(RoundedRectangle(cornerRadius: Tile.radius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func selectPerf(_ code: Int) {
        perfIndex = code
        UIControlPrefs.set(UIControlPrefs.K.perfIndex, code)
        Task { await applyPerf(code) }
    }

    /// 设备控制页统一样式的开关磁贴（与状态栏页同语言：图标块 + 标题/说明 + 右侧开关）。
    private func controlSwitchTile(icon: String, title: String, subtitle: String,
                                   tint: Color, isOn: Binding<Bool>) -> some View {
        let on = isOn.wrappedValue
        return HStack(spacing: 10) {
            IconGlyph(icon: icon, tint: tint, size: 28, strength: 0.20, inactive: !on)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                if !hideCardSubs && !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .toggleStyle(SkyMSLookSwitchStyle())
                .tint(tint)
                .labelsHidden()
        }
        .padding(.horizontal, Tile.padH)
        .padding(.vertical, Tile.padV)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .skyMSInnerPanel(radius: Tile.radius)
        .overlay(RoundedRectangle(cornerRadius: Tile.radius, style: .continuous)
            .strokeBorder(on ? tint.opacity(0.30) : .clear, lineWidth: 0.8))
        .animation(.easeOut(duration: 0.16), value: on)
    }

    // MARK: - 风扇手动档位 / 温控曲线（原「实验性」页整卡迁入，用户要求去掉实验性页）
    private var fanManualCard: some View {
        Card(title: "风扇控制", icon: "fanblades.fill", tint: Theme.cyan,
             contentPadding: 12, trailing: {
            if synced { Chip(text: fanModeLabel, color: Theme.cyan) }
        }) {
            // kext 未装时整段置灰（控件保留、布局不跳）
            if !kextOK { KextRequiredHint() }
            // 基准模式下 0x751 由全速档接管，这里整段置灰
            let benchmark = BackendService.bool(store.fan, "benchmark") ?? false
            Group {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        Text("控制方式").font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.dim2).frame(width: 62, alignment: .leading)
                        SegmentedPicker(options: isNucX15
                                        ? [("normal", "自动"), ("curve", "曲线")]
                                        : [("normal", "自动"), ("custom", "手动"), ("curve", "曲线")],
                                        selection: fanModeBinding)
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .skyMSInnerPanel(radius: Tile.panelRadius)
                    .disabled(benchmark)
                    .opacity(benchmark ? 0.45 : 1)

                    if benchmark {
                        Text(isNucX15
                             ? "基准模式开着（0x0751 bit6 = Fan Boost）。请先关掉上面的基准模式，再切换自动/曲线。"
                             : "基准模式开着（0x0751 = 0x40）。放开手动档位会把 0x0751 打回，增压失效但门还开着 —— "
                               + "请先关掉上面的基准模式。")
                            .font(.system(size: 10.5)).foregroundStyle(Theme.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if fanMode == "custom" {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("手动档位").font(.system(size: 12)).foregroundStyle(Theme.dim)
                                Spacer()
                                Text("L\(Int(fanLevel)) · \(Int(24 + fanLevel * 4.14))% 占空比")
                                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.cyan)
                            }
                            Slider(value: fanLevelBinding, in: 0...7, step: 1)
                                .tint(Theme.cyan)
                            HStack(spacing: 10) {
                                Button {
                                    Task { await applyManualLevel() }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12))
                                        Text("确定应用").font(.system(size: 12.5, weight: .semibold))
                                    }
                                }
                                .buttonStyle(SkyMSLookPrimaryButtonStyle())
                                .disabled(!levelDirty)
                                Text(levelDirty ? "有未应用的档位修改" : "滑条只是草稿，点「确定应用」才写 EC")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(levelDirty ? Theme.amber : Theme.dim2)
                                Spacer(minLength: 0)
                            }
                            Text("FAN_CTRL = 0x80 + 档位；写入前需 0x741 bit0（AP exist / 控制中心接管）在位。"
                                 + "退出「手动」或「曲线」时会自动交还档位（先放 0x751=0x00），"
                                 + "EC 随即按 0x7AB 重算 0x751。")
                                .font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(11)
                        .skyMSInnerPanel(radius: Tile.panelRadius)
                    } else if fanMode == "curve" {
                        FanCurveView()
                    } else {
                        HStack(spacing: 9) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.cyan)
                            Text(isNucX15
                                 ? "自动：EC 内置风扇曲线按官方三档接管；上面的性能模式照常生效。"
                                 : "手动与曲线都关闭：散热回到自动模式，由 EC 固件接管，上面的「散热模式」三档照常生效。")
                                .font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .skyMSInnerPanel(radius: Tile.panelRadius)
                    }
                }
                .disabled(benchmark && fanMode != "normal")
                .opacity(benchmark && fanMode != "normal" ? 0.45 : 1)
            }
            .kextGated(kextOK)
        }
    }

    private var fanModeLabel: String {
        ["normal": "自动", "custom": "手动", "curve": "曲线"][fanMode] ?? "自动"
    }

    private var fanModeBinding: Binding<String> {
        Binding(get: { fanMode }, set: { m in
            fanMode = m
            UIControlPrefs.set(UIControlPrefs.K.fanMode, m)
            if m == "custom" {
                // 选「手动」只是把滑条亮出来，真正写 EC 要等「确定应用」
                levelDirty = true
            } else {
                levelDirty = false
                Task { await applyFanMode(m) }
            }
        })
    }

    private var fanLevelBinding: Binding<Double> {
        Binding(get: { fanLevel }, set: { v in
            fanLevel = v
            levelDirty = true          // 只标脏，不写 EC
        })
    }

    /// 手动档位确认：把草稿写进 EC，并记住
    private func applyManualLevel() async {
        let lv = Int(fanLevel)
        UIControlPrefs.set(UIControlPrefs.K.fanLevel, lv)
        UIControlPrefs.set(UIControlPrefs.K.fanMode, "custom")
        let r = await backend.post("/api/fan", ["mode": "custom", "level": lv])
        if r["ok"] as? Bool == true {
            levelDirty = false
            showToast("手动档位已应用 · L\(lv) · \(Int(24 + fanLevel * 4.14))% 占空比")
        } else {
            showToast("失败：\(BackendService.string(r, "error") ?? "未知")")
            syncFromBackend()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    private func applyFanMode(_ mode: String) async {
        var body: [String: Any] = [:]
        switch mode {
        case "normal":
            body["mode"] = "normal"
        case "curve":
            body["mode"] = "curve"
            // 曲线配置以磁盘为唯一真相（helper 与 UI 两侧都读它）
            let cfg = FanCurveStore.load() ?? .default
            body["source"] = cfg.source
            body["failsafe"] = cfg.failsafeTemp
            body["points"] = cfg.points.map {
                ["temp": $0.temp, "percent": $0.percent,
                 "level": FanCurveConfig.hardwareLevel(percent: $0.percent)]
            }
            if PlatformSupport.isX15 {
                body["gpu_points"] = cfg.effectiveGpuPoints.map {
                    ["temp": $0.temp, "percent": $0.percent,
                     "level": FanCurveConfig.hardwareLevel(percent: $0.percent)]
                }
                body["independent"] = cfg.isIndependent
            }
        default:
            body["mode"] = "custom"
            body["level"] = Int(fanLevel)
        }
        let r = await backend.post("/api/fan", body)
        let name = ["normal": "自动", "custom": "手动 L\(Int(fanLevel))", "curve": "温控曲线"][mode] ?? mode
        if r["ok"] as? Bool == true {
            showToast("风扇已切换到\(name)")
        } else {
            showToast("失败：\(BackendService.string(r, "error") ?? "未知")")
            syncFromBackend()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    // MARK: - 只读回读时绝不触发的 Binding（2.8.3）
    private var thermalBinding: Binding<String> {
        Binding(get: { thermal }, set: { v in
            thermal = v
            UIControlPrefs.set(UIControlPrefs.K.thermal, v)   // 先记软件记忆
            Task { await applyThermal(Int(v) ?? 2) }
        })
    }

    private var benchmarkBinding: Binding<Bool> {
        Binding(get: { benchmark }, set: { v in
            benchmark = v
            UIControlPrefs.set(UIControlPrefs.K.benchmark, v)
            Task { await applyBenchmark(v) }
        })
    }

    /// 禁用被动散热（2.8.8 从「系统调整」搬进「散热模式」卡）
    private var passiveCoolingBinding: Binding<Bool> {
        Binding(get: { passiveCoolingDisabled }, set: { v in
            passiveCoolingDisabled = v
            UIControlPrefs.set(UIControlPrefs.K.passiveCooling, v)
            Task { await applySystem("passive_cooling_disabled", v, "禁用被动散热") }
        })
    }

    private var thermalLabel: String {
        if isNucX15 {
            return ["1": "散热 性能", "2": "散热 标准", "3": "散热 安静"][thermal] ?? "散热 —"
        }
        return ["1": "散热 性能", "2": "散热 标准", "3": "散热 安静"][thermal] ?? "散热 —"
    }

    private var powerLabel: String {
        if isNucX15 {
            switch perfIndex {
            case 0x11: return "功耗 性能"
            case 0x22: return "功耗 平衡"
            case 0x33: return "功耗 节能"
            default: return "功耗 —"
            }
        }
        switch perfIndex {
        case 0x11: return "功耗 高性能"
        case 0x22: return "功耗 平衡"
        case 0x33: return "功耗 节能"
        default: return "功耗 —"
        }
    }

    private func applyThermal(_ level: Int) async {
        let r = await backend.post("/api/fan", ["thermal": level])
        if r["ok"] as? Bool == true {
            if isNucX15 {
                showToast("已切换到散热 \(["", "性能", "标准", "安静"][max(1, min(3, level))])")
            } else {
                showToast("已切换到散热 \(["", "性能", "标准", "安静"][max(1, min(3, level))])")
            }
        } else {
            showToast("失败：\(BackendService.string(r, "error") ?? "未知")")
            // 被基准模式拒了：把记忆与界面一起弹回上一个值，别让界面骗人
            if let prev = BackendService.int(r, "thermal_level"), (1...3).contains(prev) {
                UIControlPrefs.set(UIControlPrefs.K.thermal, String(prev))
            }
            syncFromBackend()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    private func applyBenchmark(_ on: Bool) async {
        let r = await backend.post("/api/fan", ["benchmark": on])
        if r["ok"] as? Bool == true {
            if isNucX15 {
                showToast(on ? "基准模式已开启 · Fan Boost" : "基准模式已关闭 · 回到 \(thermalLabel) / \(powerLabel)")
            } else {
                showToast(on ? "基准模式已开启 · 5600 RPM" : "基准模式已关闭 · 回到 \(thermalLabel)")
            }
        } else {
            showToast("失败：\(BackendService.string(r, "error") ?? "未知")")
            UIControlPrefs.set(UIControlPrefs.K.benchmark, !on)
            syncFromBackend()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    // MARK: - 系统功耗设置（高性能 / 平衡 / 节能）
    //
    // 2026-11-07（用户要求，第三次）：外观改成与「散热模式」的 SegmentedPicker
    // **完全同构** —— 同一条 11pt 圆角外框 + 4pt 内距 + 30pt 段高 + 8pt 段圆角，
    // 未选中段透明、选中段填充；唯一区别是填充色按档位取红 / 蓝 / 绿，
    // 而不是统一蓝。这样上下两组切换器宽高、内距、圆角完全一致，只是颜色不同。
    private func applyPerf(_ code: Int) async {
        // 原厂这一下是「功耗 + 散热两组一起写」，不带 thermal_level 时
        // helper 用该功耗档的默认散热档（高性能→性能 / 平衡→标准 / 节能→安静）。
        let r = await backend.post("/api/fan", ["modeindex": code])
        if r["ok"] as? Bool == true {
            let names = isNucX15
                ? [0x11: "性能", 0x22: "平衡", 0x33: "节能"]
                : [0x11: "高性能", 0x22: "平衡", 0x33: "节能"]
            var msg = "已切换到\(names[code] ?? "")"
            if r["curve_stopped"] as? Bool == true { msg += "（已退出曲线模式）" }
            showToast(msg)
            // X15 官方功耗档与散热档独立，响应里的 thermal_level 是当前散热档真值；
            // QC71 原厂这一下同时带散热档，记忆里的散热档也要跟着更新。
            if let t = BackendService.int(r, "thermal_level"), (1...3).contains(t) {
                thermal = String(t)
                UIControlPrefs.set(UIControlPrefs.K.thermal, String(t))
            }
        } else {
            showToast("失败：\(BackendService.string(r, "error") ?? "未知")")
            syncFromBackend()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    private func applySystem(_ key: String, _ value: Bool, _ name: String) async {
        // 先写软件记忆（界面立即以记忆为准），再写 EC。
        // （3.0.4.5：「系统调整」卡迁设置页后，本页只剩「禁用被动散热」一个布尔写位用到这里。）
        if let prefKey = UIControlPrefs.prefKey(forFanKey: key) {
            UIControlPrefs.set(prefKey, value)
        }
        let r = await backend.post("/api/fan", [key: value])
        if r["ok"] as? Bool == true {
            ToastCenter.shared.showSwitch(name, value)
        } else {
            showToast("失败：\(BackendService.string(r, "error") ?? "未知")")
            // 硬件没认（触发位 toggle 语义下最容易翻反）→ 记忆回滚到相反值
            if let prefKey = UIControlPrefs.prefKey(forFanKey: key) {
                UIControlPrefs.set(prefKey, !value)
            }
            syncFromBackend()
        }
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    // MARK: - 充电阈值（2.8.8：挪到「散热模式」卡下方，横向排布更紧凑）
    private var chargeCard: some View {
        Card(title: "电池充电阈值", icon: "battery.75percent", tint: Theme.green,
             contentPadding: 12, trailing: {
            if let reached = BackendService.bool(store.fan, "charge_reached") {
                Chip(text: reached ? "已到达" : "充电中",
                     color: reached ? Theme.amber : Theme.green)
            }
        }) {
            if !kextOK { KextRequiredHint() }
            Group {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        // 环形电量表：一眼看清当前充电上限
                        ZStack {
                            Circle()
                                .stroke(Theme.barBg, lineWidth: 8)
                            Circle()
                                .trim(from: 0, to: max(0, min(1, chargeThreshold / 100)))
                                .stroke(Theme.green, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(.easeOut(duration: 0.2), value: chargeThreshold)
                            VStack(spacing: 0) {
                                Text("\(Int(chargeThreshold))")
                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.txt)
                                Text("%")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Theme.dim2)
                            }
                        }
                        .frame(width: 68, height: 68)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("充至上限后停止充电")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.txt)
                            HStack(spacing: 6) {
                                ForEach([60, 70, 80, 90, 100], id: \.self) { v in
                                    Button("\(v)%") {
                                        chargeThreshold = Double(v)
                                        Task { await applyCharge() }
                                    }
                                    .buttonStyle(SkyMSLookCompactButtonStyle(active: Int(chargeThreshold) == v))
                                }
                            }
                            Slider(value: $chargeThreshold, in: 0...100, step: 5) { editing in
                                if !editing { Task { await applyCharge() } }
                            }
                            .tint(Theme.green)
                        }
                    }
                }
                .padding(10)
                .skyMSInnerPanel(radius: Tile.panelRadius)
            }
            .kextGated(kextOK)
        }
    }

    private func applyCharge() async {
        let target = Int(chargeThreshold)
        UIControlPrefs.set(UIControlPrefs.K.charge, target)
        let r = await backend.post("/api/fan", ["charge": target])
        if r["ok"] as? Bool != true {
            showToast("失败：\(BackendService.string(r, "error") ?? "未知")")
            syncFromBackend()
        }
    }
}

// MARK: - Color → hex 工具
extension Color {
    func toHex() -> String {
        #if canImport(AppKit)
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? NSColor(self)
        return String(format: "%02X%02X%02X",
                      Int((ns.redComponent * 255).rounded()),
                      Int((ns.greenComponent * 255).rounded()),
                      Int((ns.blueComponent * 255).rounded()))
        #else
        return "000000"
        #endif
    }
}


/// 设备控制页的音频增强区：单独观察 AudioEnhanceModel，
/// 拖动音效滑块时只重算这张卡片，不再带动整页重排。
private struct ControlAudioEnhanceSection: View {
    @ObservedObject private var audio = AudioEnhanceModel.shared

    var body: some View {
        if audio.isOn {
            AudioEnhanceCard(model: audio)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}
