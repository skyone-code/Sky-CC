//
//  DriverFeaturesView.swift
//  Sky CC —— 「NVIDIA设置」侧边栏页
//
//  把 NVIDIA 驱动这一轮新增的功能开关集中到一个页面：
//   · 实时显示：HDR10 / 10-bit / VRR / 整数缩放 / 输出位深 / 色彩格式 / 范围 / 饱和度
//   · 功耗：TGP 动态功耗实时开关 + 管理器状态
//   · 启动配置：OpenCore boot-args（混合输出、显示默认值、TGP、NVPCF、GPS、NMIntelFB）
//   · 3D 配置档：/Library/GPUBundles/nvmtl/nvrm610.conf 用户区（按应用配置）
//   · 3.4.8 新功能：全局 3D 覆盖、HEVC 4:4:4 开关、硬件光追 / Vulkan 只读状态
//
//  实时 sysctl、OpenCore config.plist 和 /usr/local/etc/nvencvt.conf 都要 root，
//  helper 只读状态；写入全部走 DriverFeatureAdmin（osascript 管理员授权）。
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DriverFeaturesView: View {
    @EnvironmentObject private var backend: BackendService
    @Environment(\.hideCardSubs) private var hideCardSubs

    @State private var loaded = false
    @State private var loading = false
    @State private var busy = false
    @State private var driverVersion: String?
    @State private var gateState: NvidiaGateState = .ready
    @State private var busyLabel = "正在应用…"
    @State private var lastError: String?

    // 运行时 sysctl
    @State private var runtimeAvailable = false
    @State private var hdr = false
    @State private var tenbit = false
    @State private var vrr = false
    @State private var intscale = false
    @State private var bpc = 0
    @State private var colorFormat = 3
    @State private var colorRange = 0
    @State private var vibrance = 0
    @State private var vibranceDraft: Double = 0

    // TGP
    @State private var tgpAvailable = false
    @State private var tgpEnable = false
    @State private var tgpState: Int?
    @State private var tgpAC: Int?
    @State private var tgpLastStatus: Int?
    @State private var tgpApplies: Int?

    // 启动配置（OpenCore boot-args）
    @State private var bootArgs = ""
    @State private var bootCurrent = ""
    @State private var bootSource = "nvram"
    @State private var hybridLevel = 0
    @State private var bootHdr = false
    @State private var bootTenbit = false
    @State private var bootVrr = false
    @State private var bootIntscale = false
    @State private var bootDsr = false
    @State private var bootHidpi = false
    @State private var bootSurroundMask = 0
    @State private var bootTgp = false
    @State private var bootNvpcf = false
    @State private var bootGps = false
    @State private var bootDisableIntel = false

    // 3.4.8 全局 3D 覆盖（nvrm610.conf 用户区）
    @State private var globalVSync = "app"
    @State private var globalAniso = "app"
    @State private var globalFilter = "app"
    @State private var globalAA = "app"

    // 3.4.8 视频编码 / 图形能力
    @State private var hevc444 = true
    @State private var hevcDisabledBy: String?
    @State private var vulkanInstalled = false
    @State private var vulkanVersion: String?
    @State private var vulkanICDReady = false

    // 3D 配置档（nvrm610.conf 用户区）
    @State private var profilesConfExists = false
    @State private var profilesConfReadable = false
    @State private var profilesEnabled = true
    @State private var userProfiles: [DriverUserProfile] = []
    // 按应用配置：选应用后一次展示全部选项，只写真实驱动开关；不暴露 Bundle ID / 开关名手填
    @State private var selectedProfileAppURL: URL?
    @State private var selectedProfileAppName = ""
    @State private var selectedProfileAppIcon: NSImage?
    @State private var selectedProfileKind = "bundle"
    @State private var selectedProfileSelector = ""
    @State private var profileDraft: [String: String] = [:]

    // 页签与折叠状态
    @State private var activeTab: DriverSettingsTab = .live
    @State private var showAddProfile = false
    @State private var showBootArgs = false
    @State private var showIntelOff = false

    private var bootPending: Bool {
        loaded && bootArgs.trimmingCharacters(in: .whitespacesAndNewlines)
            != bootCurrent.trimmingCharacters(in: .whitespacesAndNewlines)
    }


    var body: some View {
            ScrollViewReader { proxy in
                PageScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        Color.clear.frame(height: 0).id("nvidia-settings-top")
                        if let lastError {
                            errorBanner(lastError)
                        }
                        ZStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 10) {
                                tabBar
                                tabContent
                            }
                            .disabled(!gateState.isReady)
                            .opacity(gateState.isReady ? 1 : 0.42)
                            if !gateState.isReady {
                                NvidiaGateOverlay(state: gateState)
                                    .frame(maxWidth: 420)
                                    .padding(.top, 22)
                                    .padding(.horizontal, 20)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(16)
                }
                .onChange(of: activeTab) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo("nvidia-settings-top", anchor: .top)
                    }
                }
            }
            .environment(\.hideCardSubs, false)
            .pageToolbarHeader(title: "NVIDIA设置",
                               sub: activeTab.pageSub,
                               icon: "display") {
                HStack(spacing: 6) {
                    if busy {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text(busyLabel)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.dim)
                                .lineLimit(1)
                        }
                        .pillShell()
                    } else if loading {
                        Text("读取中…")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.dim2)
                    } else if !gateState.isReady {
                        StatusPill(text: gateState.statusText, color: Theme.amber, dot: true)
                    } else if !runtimeAvailable && loaded {
                        StatusPill(text: "驱动接口离线", color: Theme.amber, dot: true)
                    } else {
                        if let v = driverVersion {
                            StatusPill(text: "驱动 \(v)", color: Theme.green, dot: true)
                        }
                        StatusPill(text: hybridLevel > 0 ? "混合输出 L\(hybridLevel)" : "混合输出关",
                                   color: hybridLevel > 0 ? Theme.purple : Theme.blue, dot: true)
                        if bootPending {
                            StatusPill(text: "待重启生效", color: Theme.amber, dot: true)
                        }
                    }
                    Button {
                        let gate = checkDriverVersion()
                        if gate.isReady { Task { await refresh() } }
                    } label: {
                        Group {
                            if loading {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .frame(width: 20, height: 18)
                    }
                    .buttonStyle(SkyMSLookHeaderButtonStyle())
                    .disabled(busy || loading)
                    .help("刷新驱动状态")
                }
            }
            .toastOverlay()
            .onAppear {
                refreshIfReady()
            }
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshIfReady()
            }
        }

        private func refreshIfReady() {
            guard !busy else { return }
            let gate = checkDriverVersion()
            if gate.isReady { Task { await refresh() } }
        }

        // MARK: - 页签

        private var tabBar: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(DriverSettingsTab.allCases) { tab in
                        let selected = activeTab == tab
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) { activeTab = tab }
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(selected ? tabAccent(tab) : Theme.dim2)
                                    .frame(width: 6, height: 6)
                                Text(tab.title)
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(selected ? Theme.txt : Theme.dim)
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? Color.primary.opacity(0.07) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(selected ? Color.primary.opacity(0.10) : Color.clear, lineWidth: 0.8)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8))

                if !activeTab.hint.isEmpty {
                    Text(activeTab.hint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
        }

        @ViewBuilder
        private var tabContent: some View {
            switch activeTab {
            case .live:
                liveTab
            case .boot:
                bootTab
            case .advanced:
                advancedTab
            }
        }

        private var liveTab: some View {
            VStack(alignment: .leading, spacing: 10) {
                displayLiveCard
                powerLiveCard
            }
        }

        private var bootTab: some View {
            VStack(alignment: .leading, spacing: 10) {
                bootNotice
                bootDisplayCard
                bootHybridCard
                bootPowerCard
            }
        }

        private var advancedTab: some View {
            VStack(alignment: .leading, spacing: 10) {
                global3DCard
                mediaGraphicsCard
                troubleshootingCard
            }
        }

        private func tabAccent(_ tab: DriverSettingsTab) -> Color {
            switch tab {
            case .live: return Theme.blue
            case .boot: return Theme.amber
            case .advanced: return Theme.purple
            }
        }

        // MARK: - 错误条

        @discardableResult
        private func checkDriverVersion() -> NvidiaGateState {
            let gate = NvidiaGate.state()
            gateState = gate
            driverVersion = NvidiaUpdate.installedVersion()
            return gate
        }

        private func errorBanner(_ text: String) -> some View {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.amber)
                Text(text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.txt)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button("关闭") { lastError = nil }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .skyMSInnerPanel(radius: Tile.radius)
        }

        private func noticePanel(_ text: String,
                                 icon: String = "info.circle.fill",
                                 color: Color = Theme.dim2,
                                 chip: String? = nil,
                                 chipColor: Color = Theme.amber) -> some View {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
                Text(text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let chip {
                    Chip(text: chip, color: chipColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .skyMSInnerPanel(radius: Tile.radius)
        }

        // MARK: - 立即生效：显示输出

        private var displayLiveCard: some View {
            Card(title: "显示输出", icon: "display", tint: Theme.blue,
                 badge: { DriverCardHelp(text: "画面增强：HDR10 提升亮度与色彩；10 位色深减少颜色断层；可变刷新率跟随画面帧率；整数缩放把低分辨率画面按整数倍清晰放大。\n\n信号与格式：输出位深、色彩格式、色彩范围可交给自动协商，显示异常时再手动指定；饱和度增强 -100% 为灰度，+100% 为两倍饱和度，0 为关闭。") },
                 trailing: { Chip(text: "立即生效", color: Theme.green) }) {
                VStack(alignment: .leading, spacing: 10) {
                    if loaded && !runtimeAvailable {
                        noticePanel("未检测到 NVIDIA 显示驱动运行时接口，实时开关暂不可用；可到「开机默认」写入启动配置。",
                                    icon: "exclamationmark.triangle.fill",
                                    color: Theme.amber)
                    }

                    DriverSectionLabel(text: "画面增强")

                    LazyVGrid(columns: fourColumns, spacing: 8) {
                        DriverToggleTile(title: "HDR10",
                                         on: $hdr,
                                         action: {
                                             applyLiveBool(key: "debug.nvrmfb_hdr", value: hdr ? 1 : 0,
                                                           label: "HDR10", on: hdr)
                                         },
                                         icon: "sun.max.fill", tint: Theme.amber)
                            .disabled(busy || !runtimeAvailable)

                        DriverToggleTile(title: "10 位色深扫描",
                                         on: $tenbit,
                                         action: {
                                             applyLiveBool(key: "debug.nvrmfb_tenbit", value: tenbit ? 1 : 0,
                                                           label: "10 位色深", on: tenbit)
                                         },
                                         icon: "square.stack.3d.up.fill", tint: Theme.blue)
                            .disabled(busy || !runtimeAvailable)

                        DriverToggleTile(title: "可变刷新率 VRR",
                                         on: $vrr,
                                         action: {
                                             applyLiveBool(key: "debug.nvrmfb_vrr", value: vrr ? 1 : 0,
                                                           label: "VRR", on: vrr)
                                         },
                                         icon: "waveform.path.ecg", tint: Theme.purple)
                            .disabled(busy || !runtimeAvailable)

                        DriverToggleTile(title: "整数缩放",
                                         on: $intscale,
                                         action: {
                                             applyLiveBool(key: "debug.nvrmfb_intscale", value: intscale ? 1 : 0,
                                                           label: "整数缩放", on: intscale)
                                         },
                                         note: "实验",
                                         icon: "arrow.up.left.and.arrow.down.right", tint: Theme.green)
                            .disabled(busy || !runtimeAvailable)
                    }

                    Divider().overlay(Theme.line)

                    DriverSectionLabel(text: "信号与格式")

                    LazyVGrid(columns: twoColumns, spacing: 8) {
                        DriverControlCard(title: "输出位深",
                                          options: [(0, "自动"), (8, "8-bit"), (10, "10-bit"), (12, "12-bit")],
                                          selection: $bpc,
                                          disabled: busy || !runtimeAvailable) { v in
                            applyLiveColor(key: "debug.nvrmfb_color_bpc", value: v, label: "输出位深",
                                           toast: "输出位深已设为 \(bpcLabel(v))")
                        }
                        DriverControlCard(title: "色彩格式",
                                          options: [(3, "自动"), (0, "RGB"), (1, "4:2:2"), (2, "4:4:4")],
                                          selection: $colorFormat,
                                          disabled: busy || !runtimeAvailable) { v in
                            applyLiveColor(key: "debug.nvrmfb_color_format", value: v, label: "色彩格式",
                                           toast: "色彩格式已设为 \(formatLabel(v))")
                        }
                        DriverControlCard(title: "色彩范围",
                                          options: [(0, "自动"), (1, "Full"), (2, "Limited")],
                                          selection: $colorRange,
                                          disabled: busy || !runtimeAvailable) { v in
                            applyLiveColor(key: "debug.nvrmfb_color_range", value: v, label: "色彩范围",
                                           toast: "色彩范围已设为 \(rangeLabel(v))")
                        }
                        DriverSliderControlCard(title: "饱和度增强",
                                                value: Binding(get: { vibranceDraft },
                                                               set: { vibranceDraft = $0 }),
                                                valueText: "\(Int(vibranceDraft.rounded()))",
                                                disabled: busy || !runtimeAvailable) { editing in
                            guard !editing else { return }
                            let v = Int(vibranceDraft.rounded())
                            guard v != vibrance else { return }
                            applyLiveColor(key: "debug.nvrmfb_color_vibrance", value: v, label: "饱和度增强",
                                           toast: v == 0 ? "饱和度增强已关闭" : "饱和度增强已设为 \(vibranceValueLabel(v))")
                        }
                    }
                }
            }
        }

        // MARK: - 立即生效：功耗

        private var powerLiveCard: some View {
            Card(title: "功耗", icon: "bolt.fill", tint: Theme.amber,
                 badge: { DriverCardHelp(text: "TGP 动态功耗：插电时使用更高功耗上限，用电池时自动回到默认。\n\n实时开关只控制本次开机是否跟随电源切换；重启后按「开机默认」里的功耗启动项生效。") },
                 trailing: { Chip(text: "立即生效", color: Theme.green) }) {
                VStack(alignment: .leading, spacing: 8) {
                    DriverToggleRow(title: "TGP 动态功耗",
                                    on: $tgpEnable,
                                    action: {
                                        applyLiveBool(key: "debug.nvrm_tgp_enable", value: tgpEnable ? 1 : 0,
                                                      label: "TGP", on: tgpEnable)
                                    },
                                    icon: "bolt.fill", tint: Theme.amber)
                        .disabled(busy || !tgpAvailable)

                    if tgpAvailable {
                        LazyVGrid(columns: fourColumns, spacing: 8) {
                            DriverMetricTile(label: "当前模式", value: tgpStateLabel, color: tgpStateColor)
                            DriverMetricTile(label: "当前电源", value: tgpACLabel,
                                             color: tgpAC == 1 ? Theme.blue : Theme.dim)
                            DriverMetricTile(label: "已下发", value: "\(tgpApplies ?? 0) 次", color: Theme.dim)
                            DriverMetricTile(label: "驱动状态",
                                             value: tgpLastStatus.map { String($0) } ?? "—",
                                             color: (tgpLastStatus ?? 0) == 0 ? Theme.green : Theme.amber)
                        }
                    } else {
                        noticePanel("TGP 管理器未启动，无法实时切换。请到「开机默认 → 功耗启动项」打开「TGP 管理器」并重启。",
                                    icon: "info.circle.fill",
                                    color: Theme.dim2)
                    }
                }
            }
        }

        // MARK: - 开机默认

        private var bootNotice: some View {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.amber)
                Text("以下设置写入 OpenCore 启动配置，重启后生效；修改前会自动备份原配置。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if bootPending {
                    Chip(text: "待重启生效", color: Theme.amber)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Theme.amber.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.amber.opacity(0.22), lineWidth: 0.8))
        }

        private var bootDisplayCard: some View {
            Card(title: "显示启动项", icon: "display", tint: Theme.blue,
                 badge: { DriverCardHelp(text: "开机时默认开启的显示功能：HDR10、10 位色深、VRR、整数缩放、DSR 超采样桌面、HiDPI 扩展桌面。\n\n这些设置写入 OpenCore 启动配置，重启后生效；修改前会自动备份原配置。") },
                 trailing: { Chip(text: "重启后生效", color: Theme.amber) }) {
                LazyVGrid(columns: threeColumns, spacing: 8) {
                    DriverToggleTile(title: "开机启用 HDR10",
                                     on: $bootHdr,
                                     action: { applyBootKV(key: "nvfbhdr", value: bootHdr ? "1" : nil,
                                                           label: "开机 HDR10") },
                                     icon: "sun.max.fill", tint: Theme.amber)
                        .disabled(busy)

                    DriverToggleTile(title: "开机启用 10 位色深",
                                     on: $bootTenbit,
                                     action: { applyBootKV(key: "nvfb10bit", value: bootTenbit ? "1" : nil,
                                                           label: "开机 10 位色深") },
                                     icon: "square.stack.3d.up.fill", tint: Theme.blue)
                        .disabled(busy)

                    DriverToggleTile(title: "开机启用 VRR",
                                     on: $bootVrr,
                                     action: { applyBootKV(key: "nvfbvrr", value: bootVrr ? "1" : nil,
                                                           label: "开机 VRR") },
                                     icon: "waveform.path.ecg", tint: Theme.purple)
                        .disabled(busy)

                    DriverToggleTile(title: "开机启用 整数缩放",
                                     on: $bootIntscale,
                                     action: { applyBootKV(key: "nvfbintscale", value: bootIntscale ? "1" : nil,
                                                           label: "开机整数缩放") },
                                     icon: "arrow.up.left.and.arrow.down.right", tint: Theme.green)
                        .disabled(busy)

                    DriverToggleTile(title: "DSR 超采样桌面",
                                     on: $bootDsr,
                                     action: { applyBootKV(key: "nvfbdsr", value: bootDsr ? "1" : nil,
                                                           label: "DSR 超采样桌面") },
                                     note: "实验",
                                     icon: "sparkles", tint: Theme.purple)
                        .disabled(busy)

                    DriverToggleTile(title: "HiDPI 扩展桌面",
                                     on: $bootHidpi,
                                     action: { applyBootKV(key: "nvfbhidpi", value: bootHidpi ? "1" : nil,
                                                           label: "HiDPI 扩展桌面") },
                                     icon: "macwindow", tint: Theme.blue)
                        .disabled(busy)
                }
            }
        }

        private var bootHybridCard: some View {
            Card(title: "混合输出与多屏", icon: "rectangle.on.rectangle", tint: Theme.purple,
                 badge: { DriverCardHelp(text: "混合输出：开启「准独显直连」后由 NVIDIA 渲染并直接送到内屏显示缓冲，体验接近独显直连（底层走拷贝引擎）。\n\n多屏拼接：把多台 NVIDIA 输出显示器拼成一个超宽桌面，序号按显示输出排列。") },
                 trailing: { Chip(text: "重启后生效", color: Theme.amber) }) {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(columns: twoColumns, spacing: 8) {
                        DriverControlCard(title: "混合输出",
                                          options: [(0, "关闭"), (4, "准独显直连")],
                                          selection: $hybridLevel,
                                          disabled: busy) { v in
                            applyBootKV(key: "nmhybrid",
                                        value: v == 0 ? nil : String(v),
                                        label: v == 0 ? "关闭混合输出" : "混合输出 L\(v)")
                        }
                        DriverControlCard(title: "多屏拼接",
                                          options: [(0, "关闭"), (3, "0+1"), (7, "0+1+2"), (15, "0–3"), (255, "全部")],
                                          selection: $bootSurroundMask,
                                          disabled: busy) { v in
                            applyBootKV(key: "nvfbsurround",
                                        value: v == 0 ? nil : String(v),
                                        label: "多屏拼接")
                        }
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.on.rectangle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.purple)
                        Text("当前：\(hybridDescription)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.purple.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.purple.opacity(0.18), lineWidth: 0.8))
                }
            }
        }

        private var bootPowerCard: some View {
            Card(title: "功耗启动项", icon: "bolt.fill", tint: Theme.amber,
                 badge: { DriverCardHelp(text: "TGP 管理器：开机自动启动 TGP 动态功耗管理。\nNVPCF 电源预算：显卡与 CPU 共享整机功耗预算，支持 Dynamic Boost。\nGPS 平台请求：允许显卡响应平台的电源请求，配合整机功耗管理使用。") },
                 trailing: { Chip(text: "重启后生效", color: Theme.amber) }) {
                LazyVGrid(columns: threeColumns, spacing: 8) {
                    DriverToggleTile(title: "TGP 管理器",
                                     on: $bootTgp,
                                     action: { applyBootKV(key: "nvrmtgp", value: bootTgp ? "1" : nil,
                                                           label: "TGP 管理器") },
                                     icon: "bolt.fill", tint: Theme.amber)
                        .disabled(busy)

                    DriverToggleTile(title: "NVPCF 电源预算",
                                     on: $bootNvpcf,
                                     action: { applyBootKV(key: "nvrmnvpcf", value: bootNvpcf ? "1" : nil,
                                                           label: "NVPCF") },
                                     icon: "battery.100", tint: Theme.green)
                        .disabled(busy)

                    DriverToggleTile(title: "GPS 平台请求",
                                     on: $bootGps,
                                     action: { applyBootKV(key: "nvrmgps", value: bootGps ? "1" : nil,
                                                           label: "GPS") },
                                     icon: "antenna.radiowaves.left.and.right", tint: Theme.blue)
                        .disabled(busy)
                }
            }
        }

        // MARK: - 高级与排障：3D 配置档

        // 按应用配置项（与驱动实际支持的开关和取值一致）
        private struct DriverProfileOption: Identifiable {
            enum Kind {
                /// (写入值, 显示文案)；写入值为空表示不覆盖、沿用全局
                case choice([(String, String)])
                case number(unit: String, placeholder: String)
            }
            let title: String
            let knob: String
            let kind: Kind
            var id: String { knob }
        }

        private struct DriverProfileOptionGroup: Identifiable {
            let id: String
            let title: String
            let hint: String
            let options: [DriverProfileOption]
        }

        private static let profileOptionGroups: [DriverProfileOptionGroup] = [
            DriverProfileOptionGroup(id: "graphics", title: "3D 图形", hint: "「按应用」表示不覆盖此项", options: [
                DriverProfileOption(title: "垂直同步", knob: "NVMTL_VSYNC",
                                    kind: .choice([("", "按应用"), ("on", "开启"), ("off", "关闭")])),
                DriverProfileOption(title: "各向异性过滤", knob: "NVMTL_ANISOTROPY",
                                    kind: .choice([("", "按应用"), ("off", "关闭"), ("2", "2x"), ("4", "4x"), ("8", "8x"), ("16", "16x")])),
                DriverProfileOption(title: "纹理过滤质量", knob: "NVMTL_TEXTURE_FILTER",
                                    kind: .choice([("", "按应用"), ("nearest", "最近邻"), ("bilinear", "双线性"), ("trilinear", "三线性")])),
                DriverProfileOption(title: "抗锯齿", knob: "NVMTL_AA",
                                    kind: .choice([("", "按应用"), ("off", "关闭 MSAA")])),
            ]),
            DriverProfileOptionGroup(id: "performance", title: "性能与显存", hint: "留空沿用全局设置", options: [
                DriverProfileOption(title: "帧率上限", knob: "NVMTL_FPS_LIMIT",
                                    kind: .number(unit: "帧/秒", placeholder: "跟随全局")),
                DriverProfileOption(title: "显存放置", knob: "NVK_LOCAL_MAP_SYSMEM",
                                    kind: .choice([("", "跟随全局"), ("1", "留在系统内存"), ("0", "放到显存")])),
                DriverProfileOption(title: "低延迟模式", knob: "NVMTL_GSUB_INFLIGHT",
                                    kind: .number(unit: "帧", placeholder: "跟随全局（16）")),
                DriverProfileOption(title: "着色器缓存上限", knob: "NVMTL_SPVCACHE_MAX_MB",
                                    kind: .number(unit: "MB", placeholder: "跟随全局（2048）")),
                DriverProfileOption(title: "指定显卡", knob: "NVMTL_CARD",
                                    kind: .number(unit: "号", placeholder: "跟随全局（0）")),
            ]),
            DriverProfileOptionGroup(id: "tuning", title: "驱动调优", hint: "留空沿用全局设置", options: [
                DriverProfileOption(title: "MetalFX 原生档", knob: "NVMTL_METALFX_NATIVE_PROFILE",
                                    kind: .choice([("", "跟随全局"), ("1", "开启"), ("0", "关闭")])),
                DriverProfileOption(title: "私有缓冲池", knob: "NVMTL_PRIVATE_POOL",
                                    kind: .choice([("", "跟随全局"), ("1", "开启"), ("0", "关闭")])),
                DriverProfileOption(title: "图像池", knob: "NVMTL_IMAGE_POOL",
                                    kind: .choice([("", "跟随全局"), ("1", "开启"), ("0", "关闭")])),
                DriverProfileOption(title: "预翻译着色器", knob: "NVMTL_PRETRANSLATE",
                                    kind: .choice([("", "跟随全局"), ("1", "开启"), ("0", "关闭")])),
            ]),
        ]

        private static let allProfileOptions: [DriverProfileOption] = profileOptionGroups.flatMap(\.options)
        private static let knownProfileKnobs: Set<String> = Set(allProfileOptions.map(\.knob))

        private var profileAppGroups: [DriverProfileAppGroup] {
            var order: [String] = []
            var map: [String: [DriverUserProfile]] = [:]
            for profile in userProfiles {
                let id = "\(profile.kind)|\(profile.selector)"
                if map[id] == nil {
                    order.append(id)
                    map[id] = []
                }
                map[id]?.append(profile)
            }
            return order.compactMap { id in
                guard let list = map[id], let first = list.first else { return nil }
                return DriverProfileAppGroup(id: id, kind: first.kind,
                                             selector: first.selector, profiles: list)
            }
        }

        private var profileDraftErrors: [String: String] {
            var errors: [String: String] = [:]
            for option in Self.allProfileOptions {
                let raw = (profileDraft[option.knob] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let msg = profileOptionError(option, raw: raw) { errors[option.knob] = msg }
            }
            return errors
        }

        private var profileDraftEffectiveCount: Int {
            Self.allProfileOptions.reduce(into: 0) { count, option in
                let raw = (profileDraft[option.knob] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty && profileOptionError(option, raw: raw) == nil { count += 1 }
            }
        }

        private var profileDraftInvalidMessage: String? {
            for option in Self.allProfileOptions {
                let raw = (profileDraft[option.knob] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let msg = profileOptionError(option, raw: raw) { return "\(option.title)：\(msg)" }
            }
            return nil
        }

        private var canSaveProfile: Bool {
            !busy && profilesConfExists && !selectedProfileSelector.isEmpty && profileDraftErrors.isEmpty
        }

        private func profileOptionError(_ option: DriverProfileOption, raw: String) -> String? {
            switch option.kind {
            case .choice(let choices):
                if raw.isEmpty { return nil }
                return choices.contains(where: { $0.0 == raw }) ? nil : "不支持的选项"
            case .number:
                if raw.isEmpty { return nil }
                guard let n = Int(raw) else { return "请输入整数" }
                switch option.knob {
                case "NVMTL_FPS_LIMIT":
                    return (n == 0 || (10...1000).contains(n)) ? nil : "0 或 10–1000"
                case "NVMTL_GSUB_INFLIGHT":
                    return (1...32).contains(n) ? nil : "1–32"
                case "NVMTL_SPVCACHE_MAX_MB":
                    return (n == 0 || (64...1000000).contains(n)) ? nil : "0 或 64–1000000"
                case "NVMTL_CARD":
                    return (0...7).contains(n) ? nil : "0–7"
                default:
                    return nil
                }
            }
        }

        private func normalizedProfileValue(_ option: DriverProfileOption, raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if case .number = option.kind, let n = Int(trimmed) { return String(n) }
            return trimmed
        }

        private func chooseProfileApp() {
            let panel = NSOpenPanel()
            panel.title = "选择应用"
            panel.message = "选择要单独配置图形选项的应用"
            panel.prompt = "选择"
            panel.allowedContentTypes = [.applicationBundle]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            guard panel.runModal() == .OK, let url = panel.url else { return }

            let infoURL = url.appendingPathComponent("Contents/Info.plist")
            let info = (NSDictionary(contentsOf: infoURL) as? [String: Any]) ?? [:]
            let bundleID = (info["CFBundleIdentifier"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let executable = (info["CFBundleExecutable"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackExe = url.deletingPathExtension().lastPathComponent
            if bundleID.isEmpty && executable.isEmpty && fallbackExe.isEmpty {
                lastError = "无法读取该应用的信息"
                showToast("失败：无法读取该应用的信息")
                return
            }
            selectedProfileAppURL = url
            selectedProfileAppName = (info["CFBundleDisplayName"] as? String)
                ?? (info["CFBundleName"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            selectedProfileAppIcon = NSWorkspace.shared.icon(forFile: url.path)
            if !bundleID.isEmpty {
                selectedProfileKind = "bundle"
                selectedProfileSelector = bundleID
            } else {
                selectedProfileKind = "exe"
                selectedProfileSelector = executable.isEmpty ? fallbackExe : executable
            }
            // 换了一个应用，之前填写的覆盖项全部清空
            profileDraft = [:]
        }

        private func openProfileGroup(_ group: DriverProfileAppGroup) {
            selectedProfileKind = group.kind
            selectedProfileSelector = group.selector
            if group.kind == "bundle",
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: group.selector) {
                selectedProfileAppURL = url
                let infoURL = url.appendingPathComponent("Contents/Info.plist")
                let info = (NSDictionary(contentsOf: infoURL) as? [String: Any]) ?? [:]
                selectedProfileAppName = (info["CFBundleDisplayName"] as? String)
                    ?? (info["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                selectedProfileAppIcon = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                selectedProfileAppURL = nil
                selectedProfileAppName = group.selector
                selectedProfileAppIcon = nil
            }
            var draft: [String: String] = [:]
            for option in Self.allProfileOptions { draft[option.knob] = "" }
            for profile in group.profiles where Self.knownProfileKnobs.contains(profile.knob) {
                guard let option = Self.allProfileOptions.first(where: { $0.knob == profile.knob }) else { continue }
                var stored = normalizedProfileValue(option, raw: profile.value)
                if case .choice(let choices) = option.kind,
                   !choices.contains(where: { $0.0 == stored }),
                   ["app", "auto", "default"].contains(stored.lowercased()) {
                    stored = ""
                }
                draft[profile.knob] = stored
            }
            profileDraft = draft
        }

        private func clearProfileSelection() {
            selectedProfileAppURL = nil
            selectedProfileAppName = ""
            selectedProfileAppIcon = nil
            selectedProfileKind = "bundle"
            selectedProfileSelector = ""
            profileDraft = [:]
        }

        private func resetProfileDraft() {
            profileDraft = [:]
        }

        private var profileAppPicker: some View {
            Button(action: chooseProfileApp) {
                HStack(spacing: 8) {
                    if let icon = selectedProfileAppIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 20, height: 20)
                    } else {
                        Image(systemName: selectedProfileSelector.isEmpty ? "app.badge.plus" : "app.fill")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.purple)
                            .frame(width: 20, height: 20)
                    }
                    if selectedProfileSelector.isEmpty {
                        Text("选择应用…")
                            .foregroundStyle(Theme.dim)
                    } else {
                        Text(selectedProfileAppName.isEmpty ? selectedProfileSelector : selectedProfileAppName)
                            .foregroundStyle(Theme.txt)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text("更换")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.dim2)
                    }
                    if selectedProfileSelector.isEmpty { Spacer(minLength: 0) }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                }
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy || !profilesConfExists)
        }

        private func profileDraftBinding(_ option: DriverProfileOption) -> Binding<String> {
            Binding(get: { profileDraft[option.knob] ?? "" },
                    set: { profileDraft[option.knob] = $0 })
        }

        private func profileChoiceControl(_ option: DriverProfileOption, choices: [(String, String)]) -> some View {
            let current = profileDraft[option.knob] ?? ""
            let label = choices.first(where: { $0.0 == current })?.1
                ?? (current.isEmpty ? (choices.first?.1 ?? "跟随全局") : current)
            return Menu {
                ForEach(choices.indices, id: \.self) { idx in
                    let choice = choices[idx]
                    Button {
                        profileDraft[option.knob] = choice.0
                    } label: {
                        if choice.0 == current {
                            Label(choice.1, systemImage: "checkmark")
                        } else {
                            Text(choice.1)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(current.isEmpty ? Theme.dim : Theme.txt)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                }
                .padding(.horizontal, 8)
                .frame(width: 132, height: 28)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }

        private func profileNumberControl(_ option: DriverProfileOption, unit: String, placeholder: String, invalid: Bool) -> some View {
            HStack(spacing: 4) {
                TextField(placeholder, text: profileDraftBinding(option))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.txt)
                    .multilineTextAlignment(.leading)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .frame(width: 132, height: 28)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(invalid ? Theme.amber.opacity(0.85) : Color.primary.opacity(0.08),
                              lineWidth: invalid ? 1.2 : 0.8))
        }

        private func profileOptionRow(_ option: DriverProfileOption, invalid: Bool) -> some View {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                        .lineLimit(1)
                    Text(option.knob)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                switch option.kind {
                case .choice(let choices):
                    profileChoiceControl(option, choices: choices)
                case .number(let unit, let placeholder):
                    profileNumberControl(option, unit: unit, placeholder: placeholder, invalid: invalid)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .skyMSInnerPanel(radius: 8)
            .help(profileDraftErrors[option.knob] ?? option.knob)
        }

        private var addProfileForm: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.purple)
                    Text(selectedProfileSelector.isEmpty ? "选择应用" : "按应用配置")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.txt)
                    Spacer(minLength: 4)
                }

                profileAppPicker

                if selectedProfileSelector.isEmpty {
                    Text("选择应用后即可设置下方全部图形选项；未设置的项沿用全局设置。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Self.profileOptionGroups) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    DriverSectionLabel(text: group.title)
                                    Text(group.hint)
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.dim2)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                LazyVGrid(columns: twoColumns, spacing: 6) {
                                    ForEach(group.options) { option in
                                        profileOptionRow(option,
                                                         invalid: profileDraftErrors[option.knob] != nil)
                                    }
                                }
                            }
                        }

                        if let invalid = profileDraftInvalidMessage {
                            Text(invalid)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Divider().overlay(Theme.line)

                        HStack(spacing: 8) {
                            Text("已设置 \(profileDraftEffectiveCount) 项 · 其余沿用全局设置")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.dim2)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            SecondaryButton(title: "重置", icon: "arrow.counterclockwise") {
                                resetProfileDraft()
                            }
                            .disabled(busy || !profilesConfExists)
                            SecondaryButton(title: "保存配置", icon: "checkmark", tint: Theme.purple,
                                            isActive: canSaveProfile) {
                                applySaveProfile()
                            }
                            .disabled(!canSaveProfile)
                            .opacity(canSaveProfile ? 1 : 0.5)
                        }
                    }
                    .disabled(busy || !profilesConfExists)
                }

                Text("保存后写入 nvrm610.conf 用户区，退出并重新打开目标应用生效。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardNote()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .skyMSInnerPanel(radius: Tile.radius)
        }

        private var global3DCard: some View {
            Card(title: "3D 图形", icon: "slider.horizontal.3", tint: Theme.blue,
                 badge: { DriverCardHelp(text: "全局默认：垂直同步、各向异性过滤、纹理过滤、抗锯齿的全局覆盖，未单独配置的应用使用这里的设置。\n\n按应用配置档：为指定应用单独设置显存放置、帧率上限、MetalFX 等选项；关闭后全部不生效。配置写入 nvrm610.conf 用户区，驱动更新后仍会保留，重开应用后生效。") },
                 trailing: {
                     HStack(spacing: 6) {
                         Chip(text: "3.4.8+", color: Theme.purple)
                         Chip(text: "重开应用生效", color: Theme.green)
                     }
                 }) {
                VStack(alignment: .leading, spacing: 10) {
                    if loaded && !profilesConfExists {
                        noticePanel("未找到 NVMTL 驱动配置文件；安装 NVMTL 驱动后可用。",
                                    icon: "info.circle.fill", color: Theme.dim2)
                    }

                    HStack(spacing: 6) {
                        DriverSectionLabel(text: "全局默认")
                        Spacer(minLength: 4)
                        Text("未单独配置的应用使用")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.dim2)
                    }

                    LazyVGrid(columns: twoColumns, spacing: 8) {
                        DriverControlCard(title: "垂直同步",
                                          options: [("app", "按应用"), ("on", "开启"), ("off", "关闭")],
                                          selection: $globalVSync,
                                          disabled: busy || !profilesConfExists) { v in
                            applyGlobal3D(key: "NVMTL_VSYNC", value: v, label: "垂直同步",
                                          toast: v == "app" ? "垂直同步已恢复按应用" : "垂直同步已设为\(v == "on" ? "开启" : "关闭")")
                        }
                        DriverControlCard(title: "各向异性过滤",
                                          options: [("app", "按应用"), ("off", "关闭"), ("2", "2x"), ("4", "4x"), ("8", "8x"), ("16", "16x")],
                                          selection: $globalAniso,
                                          disabled: busy || !profilesConfExists) { v in
                            applyGlobal3D(key: "NVMTL_ANISOTROPY", value: v, label: "各向异性过滤",
                                          toast: v == "app" ? "各向异性过滤已恢复按应用"
                                                            : "各向异性过滤已设为 \(v == "off" ? "关闭" : v + "x")")
                        }
                        DriverControlCard(title: "纹理过滤",
                                          options: [("app", "按应用"), ("nearest", "最近邻"), ("bilinear", "双线性"), ("trilinear", "三线性")],
                                          selection: $globalFilter,
                                          disabled: busy || !profilesConfExists) { v in
                            let label: String = {
                                switch v {
                                case "nearest": return "最近邻"
                                case "bilinear": return "双线性"
                                case "trilinear": return "三线性"
                                default: return "按应用"
                                }
                            }()
                            applyGlobal3D(key: "NVMTL_TEXTURE_FILTER", value: v, label: "纹理过滤",
                                          toast: v == "app" ? "纹理过滤已恢复按应用" : "纹理过滤已设为 \(label)")
                        }
                        DriverControlCard(title: "抗锯齿",
                                          options: [("app", "按应用"), ("off", "强制关闭")],
                                          selection: $globalAA,
                                          disabled: busy || !profilesConfExists) { v in
                            applyGlobal3D(key: "NVMTL_AA", value: v, label: "抗锯齿",
                                          toast: v == "app" ? "抗锯齿已恢复按应用" : "已强制关闭 MSAA")
                        }
                    }

                    Divider().overlay(Theme.line)

                    DriverToggleTile(title: "按应用配置档",
                                     on: $profilesEnabled,
                                     action: { applyProfilesEnabled() },
                                     icon: "cube.transparent", tint: Theme.purple)
                        .disabled(busy || !profilesConfExists)

                    if loaded && profilesConfExists && !profilesConfReadable {
                        noticePanel("配置文件存在但当前不可读，无法读取现有配置档；请检查文件权限。")
                    }

                    Divider().overlay(Theme.line)

                    HStack(spacing: 6) {
                        DriverSectionLabel(text: "自定义配置")
                        Spacer(minLength: 4)
                        if !userProfiles.isEmpty {
                            Text("\(profileAppGroups.count) 个应用 · \(userProfiles.count) 项")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.dim2)
                        }
                        SecondaryButton(title: showAddProfile ? "收起" : "添加配置",
                                        icon: showAddProfile ? "chevron.up" : "plus",
                                        tint: Theme.purple) {
                            withAnimation(.easeOut(duration: 0.15)) {
                                if !showAddProfile { clearProfileSelection() }
                                showAddProfile.toggle()
                            }
                        }
                        .disabled(busy || !profilesConfExists)
                        .opacity((busy || !profilesConfExists) ? 0.5 : 1)
                    }

                    if userProfiles.isEmpty {
                        if !showAddProfile {
                            Text("暂无自定义配置")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.dim2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .skyMSInnerPanel(radius: Tile.radius)
                        }
                    } else {
                        ForEach(profileAppGroups) { group in
                            DriverProfileAppRow(group: group,
                                                disabled: busy || !profilesConfExists,
                                                onEdit: {
                                                    withAnimation(.easeOut(duration: 0.15)) {
                                                        openProfileGroup(group)
                                                        showAddProfile = true
                                                    }
                                                },
                                                onRemove: { applyRemoveProfileGroup(group) })
                        }
                    }

                    if showAddProfile {
                        addProfileForm
                            .transition(.opacity)
                    }

                    Text("写入 nvrm610.conf · 配置保存在驱动保留区")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        // MARK: - 高级与排障：3.4.8 视频编码与图形能力

        private var mediaGraphicsCard: some View {
            Card(title: "媒体与图形", icon: "film.fill", tint: Theme.green,
                 badge: { DriverCardHelp(text: "HEVC 4:4:4 优先：Screen Sharing 高性能模式默认使用 HEVC Main 4:4:4，关闭后回退常规档位；关闭会写入 NVENCVT_HEVC_444=0，重新打开会恢复默认，修改后重开应用生效。\n\n图形能力为只读状态：硬件光追在 3.4.8 起默认启用；Vulkan Loader 供 Vulkan 应用经 NVK 使用。") },
                 trailing: { Chip(text: "3.4.8+", color: Theme.purple) }) {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geo in
                        let colW = max(0, (geo.size.width - 16) / 3)
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 6) {
                                DriverSectionLabel(text: "视频编码")
                                    .frame(height: 20)
                                DriverToggleTile(title: "HEVC 4:4:4 优先",
                                                 on: $hevc444,
                                                 action: { applyHEVC444() },
                                                 icon: "film.fill", tint: Theme.blue)
                                    .disabled(busy)
                            }
                            .frame(width: colW, alignment: .leading)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    DriverSectionLabel(text: "图形能力")
                                    Spacer(minLength: 4)
                                    Chip(text: "只读", color: Theme.dim)
                                }
                                .frame(height: 20)

                                HStack(spacing: 8) {
                                    DriverMetricTile(label: "硬件光追（3.4.8+）",
                                                     value: rayTracingValue,
                                                     color: rayTracingColor)
                                    DriverMetricTile(label: "Vulkan Loader",
                                                     value: vulkanValue,
                                                     color: vulkanColor)
                                }
                            }
                            .frame(width: colW * 2 + 8, alignment: .leading)
                        }
                    }
                    .frame(height: 66)

                    if hevcDisabledBy == "nvrm610" {
                        noticePanel("当前由 nvrm610.conf 的 NVMTL_NVENC_HEVC_444=0 关闭；打开此开关时会一并清除该覆盖。",
                                    icon: "info.circle.fill", color: Theme.dim2)
                    }
                }
            }
        }

        // MARK: - 高级与排障：排障与启动参数

        private var troubleshootingCard: some View {
            Card(title: "排障与启动参数", icon: "wrench.and.screwdriver.fill", tint: Theme.amber,
                 badge: { DriverCardHelp(text: "当前启动参数：查看实际生效的 boot-args。\n\n禁用 NMIntelFB：排障用，临时停用内屏显示驱动，正常使用不要开启。\n\n修改启动项前会自动备份 OpenCore 配置；RTD3 因已知冻屏问题暂不提供开关。") }) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 6) {
                            DriverDisclosureRow(title: "当前启动参数",
                                                icon: "terminal.fill", tint: Theme.green,
                                                chip: bootSource == "oc_config" ? "OpenCore 配置" : "当前 NVRAM",
                                                chipColor: bootSource == "oc_config" ? Theme.green : Theme.dim,
                                                expanded: $showBootArgs)
                            if showBootArgs {
                                Text(bootArgs.isEmpty ? "（空）" : bootArgs)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(4)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .skyMSInnerPanel(radius: Tile.radius)
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)

                        VStack(alignment: .leading, spacing: 6) {
                            DriverDisclosureRow(title: "禁用 NMIntelFB",
                                                icon: "wrench.and.screwdriver.fill", tint: Theme.amber,
                                                chip: "排障", chipColor: Theme.amber,
                                                expanded: $showIntelOff)
                            if showIntelOff {
                                DriverToggleTile(title: "禁用 NMIntelFB",
                                                 on: $bootDisableIntel,
                                                 action: { applyBootFlag(token: "-nmintelfboff", on: bootDisableIntel,
                                                                         label: "禁用 NMIntelFB") },
                                                 note: "排障",
                                                 icon: "wrench.and.screwdriver.fill", tint: Theme.amber)
                                    .disabled(busy)
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }

                    Text("修改前自动备份 OpenCore 配置 · RTD3 暂不提供开关")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .animation(.easeOut(duration: 0.15), value: showBootArgs)
                .animation(.easeOut(duration: 0.15), value: showIntelOff)
            }
        }

        private var twoColumns: [GridItem] {
            [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        }

        private var threeColumns: [GridItem] {
            [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        }

        private var fourColumns: [GridItem] {
            Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
        }

    // MARK: - 状态读取与映射

    @MainActor
    private func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            if let d = try await backend.getJSON("/api/driver") as? [String: Any] {
                applyState(d)
                loaded = true
            } else {
                lastError = "无法解析 /api/driver 返回"
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    @MainActor
    private func refreshAfterAction() async {
        do {
            if let d = try await backend.getJSON("/api/driver") as? [String: Any] {
                applyState(d)
                loaded = true
            }
        } catch {
            // 操作已经成功，状态回读失败不覆盖结果提示；保留上次状态
        }
    }

    @MainActor
    private func applyState(_ d: [String: Any]) {
        runtimeAvailable = (d["available"] as? Bool) ?? false
        let rt = (d["runtime"] as? [String: Any]) ?? [:]
        hdr = (rt["hdr"] as? Int ?? 0) != 0
        tenbit = (rt["tenbit"] as? Int ?? 0) != 0
        vrr = (rt["vrr"] as? Int ?? 0) != 0
        intscale = (rt["intscale"] as? Int ?? 0) != 0
        bpc = rt["bpc"] as? Int ?? 0
        colorFormat = rt["format"] as? Int ?? 3
        colorRange = rt["range"] as? Int ?? 0
        vibrance = rt["vibrance"] as? Int ?? 0
        vibranceDraft = Double(vibrance)

        let tgp = (d["tgp"] as? [String: Any]) ?? [:]
        tgpAvailable = (tgp["available"] as? Bool) ?? false
        tgpEnable = (rt["tgp_enable"] as? Int ?? 0) != 0
        tgpState = tgp["state"] as? Int
        tgpAC = tgp["ac"] as? Int
        tgpLastStatus = tgp["last_status"] as? Int
        tgpApplies = tgp["applies"] as? Int

        let boot = (d["boot"] as? [String: Any]) ?? [:]
        bootArgs = (boot["args"] as? String) ?? ""
        bootCurrent = (boot["current"] as? String) ?? ""
        bootSource = (boot["source"] as? String) ?? "nvram"
        applyBootFlags(bootArgs)

        let prof = (d["profiles"] as? [String: Any]) ?? [:]
        profilesConfExists = (prof["conf_exists"] as? Bool) ?? false
        profilesConfReadable = (prof["conf_readable"] as? Bool) ?? false
        profilesEnabled = (prof["enabled"] as? Bool) ?? true
        userProfiles = ((prof["user"] as? [[String: Any]]) ?? []).compactMap { item in
            guard let id = item["id"] as? String,
                  let kind = item["kind"] as? String,
                  let selector = item["selector"] as? String,
                  let knob = item["knob"] as? String,
                  let value = item["value"] as? String else { return nil }
            return DriverUserProfile(id: id, kind: kind, selector: selector, knob: knob, value: value)
        }

        let overrides = (prof["overrides"] as? [String: String]) ?? [:]
        globalVSync = overrides["NVMTL_VSYNC"] ?? "app"
        globalAniso = overrides["NVMTL_ANISOTROPY"] ?? "app"
        globalFilter = overrides["NVMTL_TEXTURE_FILTER"] ?? "app"
        globalAA = overrides["NVMTL_AA"] ?? "app"

        let hevc = (d["hevc"] as? [String: Any]) ?? [:]
        hevc444 = (hevc["enabled"] as? Bool) ?? true
        hevcDisabledBy = hevc["disabled_by"] as? String

        let vk = (d["vulkan"] as? [String: Any]) ?? [:]
        vulkanInstalled = (vk["loader_installed"] as? Bool) ?? false
        vulkanVersion = vk["loader_version"] as? String
        vulkanICDReady = (vk["icd_ready"] as? Bool) ?? false
    }

    @MainActor
    private func applyBootFlags(_ raw: String) {
        let f = NativeDriverFeatures.parseBootArgs(raw)
        hybridLevel = (f["hybrid_level"] as? Int) ?? 0
        bootHdr = (f["nvfbhdr"] as? Bool) ?? false
        bootTenbit = (f["nvfb10bit"] as? Bool) ?? false
        bootVrr = (f["nvfbvrr"] as? Bool) ?? false
        bootIntscale = (f["nvfbintscale"] as? Bool) ?? false
        bootDsr = (f["nvfbdsr"] as? Bool) ?? false
        bootHidpi = (f["nvfbhidpi"] as? Bool) ?? false
        bootSurroundMask = (f["nvfbsurround"] as? Int) ?? 0
        bootTgp = (f["nvrmtgp"] as? Bool) ?? false
        bootNvpcf = (f["nvrmnvpcf"] as? Bool) ?? false
        bootGps = (f["nvrmgps"] as? Bool) ?? false
        bootDisableIntel = (f["nmintelfboff"] as? Bool) ?? false
    }

    // MARK: - 写入

    private func applyLiveBool(key: String, value: Int, label: String, on: Bool) {
        guard !busy else { return }
        busy = true
        busyLabel = "正在应用 \(label)…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.setLiveSysctl(key: key, value: value)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    showToast(on ? "已打开 \(label)" : "已关闭 \(label)")
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
            }
        }
    }

    private func applyLiveColor(key: String, value: Int, label: String, toast: String) {
        guard !busy else { return }
        busy = true
        busyLabel = "正在应用 \(label)…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.setLiveSysctl(key: key, value: value)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    showToast(toast)
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
            }
        }
    }

    private func applyBootKV(key: String, value: String?, label: String) {
        applyBoot(label: label) {
            DriverFeatureAdmin.setBootKV(key: key, value: value)
        }
    }

    private func applyBootFlag(token: String, on: Bool, label: String) {
        applyBoot(label: label) {
            DriverFeatureAdmin.setBootFlag(token: token, on: on)
        }
    }

    private func applyBoot(label: String, _ work: @escaping () -> DriverFeatureAdmin.RunResult) {
        guard !busy else { return }
        busy = true
        busyLabel = "正在写入 \(label)…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = work()
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    if let newArgs = DriverFeatureAdmin.bootArgs(from: r.output) {
                        bootArgs = newArgs
                        bootSource = "oc_config"
                        applyBootFlags(newArgs)
                    }
                    showToast("\(label) 已写入，重启后生效")
                    if DriverFeatureAdmin.bootArgs(from: r.output) == nil {
                        Task { await refreshAfterAction() }
                    }
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                    Task { await refreshAfterAction() }
                }
            }
        }
    }

    private func applyProfilesEnabled() {
        guard !busy else { return }
        let on = profilesEnabled
        busy = true
        busyLabel = "正在写入配置档总开关…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.setProfilesEnabled(on: on)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    showToast(on ? "已启用按应用配置档" : "已关闭全部按应用配置档")
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
            }
        }
    }

    private func applyGlobal3D(key: String, value: String, label: String, toast: String) {
        guard !busy else { return }
        busy = true
        busyLabel = "正在写入 \(label)…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.setGlobal3D(key: key, value: value)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    showToast("\(toast)，重开应用后生效")
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
            }
        }
    }

    private func applyHEVC444() {
        guard !busy else { return }
        let on = hevc444
        busy = true
        busyLabel = "正在设置 HEVC 4:4:4…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.setHEVC444(on: on)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    showToast(on ? "HEVC 4:4:4 已恢复默认开启，重开应用后生效"
                                 : "HEVC 4:4:4 已关闭，重开应用后生效")
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
            }
        }
    }

    private func applySaveProfile() {
        guard !busy else { return }
        let kind = selectedProfileKind
        let selector = selectedProfileSelector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selector.isEmpty else { return }
        if let invalid = profileDraftInvalidMessage {
            lastError = invalid
            showToast("失败：\(invalid)")
            return
        }

        var setValues: [(knob: String, value: String)] = []
        var desiredKnobs = Set<String>()
        for option in Self.allProfileOptions {
            let raw = (profileDraft[option.knob] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { continue }
            let normalized = normalizedProfileValue(option, raw: raw)
            if let reason = NativeDriverFeatures.validateUserProfile(kind: kind, selector: selector,
                                                                     knob: option.knob, value: normalized) {
                lastError = reason
                showToast("失败：\(reason)")
                return
            }
            setValues.append((knob: option.knob, value: normalized))
            desiredKnobs.insert(option.knob)
        }

        // 该应用已有的、属于本表单的开关但本次被清空 → 删除；表单之外的未知开关保持不动
        var removeKnobs: [String] = []
        for profile in userProfiles where profile.kind == kind && profile.selector == selector {
            if Self.knownProfileKnobs.contains(profile.knob),
               !desiredKnobs.contains(profile.knob),
               !removeKnobs.contains(profile.knob) {
                removeKnobs.append(profile.knob)
            }
        }

        let appName = selectedProfileAppName.isEmpty ? selector : selectedProfileAppName
        let savedCount = setValues.count
        busy = true
        busyLabel = "正在保存按应用配置…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.saveUserProfile(kind: kind, selector: selector,
                                                       setValues: setValues, removeKnobs: removeKnobs)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    withAnimation(.easeOut(duration: 0.15)) {
                        clearProfileSelection()
                        showAddProfile = false
                    }
                    showToast(savedCount > 0
                              ? "已保存 \(appName) 的 \(savedCount) 项配置"
                              : "已清除 \(appName) 的按应用配置")
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
            }
        }
    }

    private func applyRemoveProfileGroup(_ group: DriverProfileAppGroup) {
        guard !busy else { return }
        var knobs: [String] = []
        for profile in group.profiles where !knobs.contains(profile.knob) {
            knobs.append(profile.knob)
        }
        let kind = group.kind
        let selector = group.selector
        busy = true
        busyLabel = "正在移除按应用配置…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.saveUserProfile(kind: kind, selector: selector,
                                                       setValues: [], removeKnobs: knobs)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    if selectedProfileKind == kind && selectedProfileSelector == selector {
                        withAnimation(.easeOut(duration: 0.15)) {
                            clearProfileSelection()
                            showAddProfile = false
                        }
                    }
                    showToast("已移除 \(selector) 的按应用配置")
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
            }
        }
    }

    // MARK: - 显示文案

    private func showToast(_ s: String) { ToastCenter.shared.show(s) }

    private func bpcLabel(_ v: Int) -> String {
        v == 0 ? "自动" : "\(v)-bit"
    }
    private func formatLabel(_ v: Int) -> String {
        switch v { case 0: return "RGB"; case 1: return "YCbCr 4:2:2"; case 2: return "YCbCr 4:4:4"; default: return "自动" }
    }
    private func rangeLabel(_ v: Int) -> String {
        switch v { case 1: return "Full"; case 2: return "Limited"; default: return "自动" }
    }
    private func vibranceValueLabel(_ v: Int) -> String {
        if v == 0 { return "关闭" }
        return v > 0 ? "+\(v)%" : "\(v)%"
    }

    private var tgpStateLabel: String {
        switch tgpState ?? -1 { case 1: return "开启"; case 0: return "关闭"; default: return "未下发" }
    }
    private var tgpACLabel: String {
        switch tgpAC ?? -1 { case 1: return "AC"; case 0: return "电池"; default: return "未知" }
    }
    private var tgpStateColor: Color {
        switch tgpState ?? -1 { case 1: return Theme.green; case 0: return Theme.dim; default: return Theme.amber }
    }
    private var rayTracingAvailable: Bool {
        guard let v = driverVersion else { return false }
        return NvidiaUpdate.isVersionAtLeast(v, minimum: "3.4.8")
    }
    private var rayTracingValue: String {
        rayTracingAvailable ? "已启用" : "未启用"
    }
    private var rayTracingColor: Color { rayTracingAvailable ? Theme.green : Theme.amber }

    private var vulkanValue: String {
        guard vulkanInstalled else { return "未安装" }
        let v = vulkanVersion ?? "已安装"
        return vulkanICDReady ? v : "\(v) · ICD 未就绪"
    }
    private var vulkanColor: Color {
        vulkanInstalled && vulkanICDReady ? Theme.green : Theme.amber
    }

    private var hybridDescription: String {
        switch hybridLevel {
        case 1: return "复制 · 把 NVIDIA 画面复制到内屏显示路径"
        case 2: return "导入 · 内屏从 NVIDIA 画面缓冲取图"
        case 3: return "自有缓冲 · 使用 NVIDIA 自有显示缓冲"
        case 4: return "准独显直连 · 由 NVIDIA 渲染后直接拷贝到内屏显示，延迟最低"
        default: return "关闭 · 内屏保持原有显示路径"
        }
    }
}

// MARK: - 页签定义

private enum DriverSettingsTab: String, CaseIterable, Identifiable {
    case live, boot, advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .live: return "立即生效"
        case .boot: return "开机默认"
        case .advanced: return "高级与排障"
        }
    }

    var icon: String {
        switch self {
        case .live: return "bolt.fill"
        case .boot: return "clock.arrow.circlepath"
        case .advanced: return "slider.horizontal.3"
        }
    }

    var pageSub: String {
        switch self {
        case .live: return "显示输出与功耗实时调节，改动立即生效"
        case .boot: return "写入 OpenCore 启动配置，重启后生效"
        case .advanced: return "3D 覆盖、配置档与启动排障"
        }
    }

    var hint: String {
        switch self {
        case .live: return "立即生效 · 修改后马上应用，重启会回到「开机默认」里的设置；卡片标题旁 ? 查看本卡说明"
        case .boot: return ""
        case .advanced: return "全局 3D 设置作为默认，按应用配置档可单独覆盖；卡片标题旁 ? 查看本卡说明"
        }
    }
}

// MARK: - 通用小组件

private struct DriverSectionLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(SkyCCMTheme.accentGradient)
                .frame(width: 3, height: 12)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.dim)
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }
}

/// 卡片标题右侧统一的帮助问号入口。
private struct DriverCardHelp: View {
    let text: String
    @State private var show = false

    var body: some View {
        Button {
            show.toggle()
        } label: {
            Text("?")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Theme.dim)
                .frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.8))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 3)
        .popover(isPresented: $show, arrowEdge: .bottom) {
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.txt)
                .frame(width: 300, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
        }
    }
}

/// 磁贴里的小标签（实验 / 排障）。
private struct DriverNoteBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(Theme.amber)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Theme.amber.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .lineLimit(1)
    }
}

/// 开关磁贴：三页统一 40px 高、22px 图标、12px 标题、36×16 开关。
private struct DriverToggleTile: View {
    let title: String
    @Binding var on: Bool
    let action: () -> Void
    var note: String? = nil
    var icon: String = "switch.2"
    var tint: Color = Theme.blue

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.16))
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 22, height: 22)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                if let note {
                    DriverNoteBadge(text: note)
                }
            }
            Spacer(minLength: 4)

            Toggle("", isOn: Binding(
                get: { on },
                set: { v in on = v; action() }))
                .toggleStyle(SkyMSLookSwitchStyle(trackWidth: 36, trackHeight: 16, knobSize: 12))
                .tint(Theme.blue)
                .labelsHidden()
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
        .skyMSInnerPanel(radius: 10)
    }
}

/// 不带外框的开关行（用于卡片内的单条开关，如 TGP 动态功耗）。
private struct DriverToggleRow: View {
    let title: String
    @Binding var on: Bool
    let action: () -> Void
    var note: String? = nil
    var icon: String = "switch.2"
    var tint: Color = Theme.blue

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.16))
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 22, height: 22)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                if let note {
                    DriverNoteBadge(text: note)
                }
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { on },
                set: { v in on = v; action() }))
                .toggleStyle(SkyMSLookSwitchStyle(trackWidth: 36, trackHeight: 16, knobSize: 12))
                .tint(Theme.blue)
                .labelsHidden()
        }
        .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30, alignment: .leading)
    }
}

/// 只读指标格：统一 40px 高，小标签 + 数值。
private struct DriverMetricTile: View {
    let label: String
    let value: String
    var color: Color = Theme.dim

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
        .skyMSInnerPanel(radius: 10)
    }
}

/// 分段控件：与三页设计稿一致的 26px 总高、10.5px 字号、蓝紫渐变选中态。
private struct DriverSegmented<T: Equatable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var disabled = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                let selected = opt.0 == selection
                Button {
                    guard !disabled else { return }
                    withAnimation(.easeOut(duration: 0.15)) { selection = opt.0 }
                } label: {
                    Text(opt.1)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : Theme.dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .frame(height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? AnyShapeStyle(SkyCCMTheme.accentGradient) : AnyShapeStyle(Color.clear))
                                .shadow(color: selected ? Color.black.opacity(0.18) : .clear, radius: 2, x: 0, y: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8))
        .opacity(disabled ? 0.55 : 1)
        .disabled(disabled)
    }
}

/// 控制卡：标题在上、分段控件在下，三页统一 76px 高。
private struct DriverControlCard<T: Equatable>: View {
    let title: String
    let options: [(T, String)]
    @Binding var selection: T
    let disabled: Bool
    let onChange: (T) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.txt)
                .lineLimit(1)
            DriverSegmented(options: options,
                            selection: Binding(get: { selection },
                                               set: { v in
                                                   guard !disabled, v != selection else { return }
                                                   selection = v
                                                   onChange(v)
                                               }),
                            disabled: disabled)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .skyMSInnerPanel(radius: 10)
    }
}

/// 滑块控制卡：饱和度和其它设置共用 76px 控制卡尺寸。
private struct DriverSliderControlCard: View {
    let title: String
    @Binding var value: Double
    let valueText: String
    let disabled: Bool
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.txt)
                .lineLimit(1)
            HStack(spacing: 8) {
                Text(valueText)
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.dim)
                    .frame(width: 32, alignment: .leading)
                Slider(value: $value, in: -100...100, step: 1) { editing in
                    onEditingChanged(editing)
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .skyMSInnerPanel(radius: 10)
        .opacity(disabled ? 0.55 : 1)
        .disabled(disabled)
    }
}

/// 可折叠排障磁贴：统一 40px 高，点击展开详情。
private struct DriverDisclosureRow: View {
    let title: String
    let icon: String
    let tint: Color
    let chip: String
    let chipColor: Color
    @Binding var expanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.16))
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 22, height: 22)

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Chip(text: chip, color: chipColor)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.dim2)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
        .skyMSInnerPanel(radius: 10)
    }
}

// MARK: - 3D 配置档行

private struct DriverUserProfile: Identifiable {
    let id: String
    let kind: String
    let selector: String
    let knob: String
    let value: String
}

private struct DriverProfileAppGroup: Identifiable {
    let id: String
    let kind: String
    let selector: String
    let profiles: [DriverUserProfile]
}

private struct DriverProfileAppRow: View {
    let group: DriverProfileAppGroup
    let disabled: Bool
    let onEdit: () -> Void
    let onRemove: () -> Void

    private var summary: String {
        let lines = group.profiles.map { "\($0.knob)=\($0.value)" }
        if lines.count <= 2 { return lines.joined(separator: " · ") }
        return lines.prefix(2).joined(separator: " · ") + " 等 \(lines.count) 项"
    }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.purple.opacity(0.14))
                Image(systemName: group.kind == "bundle" ? "app.fill" : "terminal.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.purple)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(group.selector)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(summary)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)

            Button(action: onEdit) {
                Text("编辑")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.purple.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
            .help("编辑这个应用的按应用配置")

            Button(action: onRemove) {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.amber)
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
            .help("移除这个应用的全部按应用配置")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .skyMSInnerPanel(radius: Tile.radius)
    }
}
