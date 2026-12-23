//
//  DriverFeaturesView.swift
//  Sky CC —— 「NVIDIA设置」侧边栏页
//
//  把 NVIDIA 驱动这一轮新增的功能开关集中到一个页面：
//   · 实时显示：HDR10 / 10-bit / VRR / 整数缩放 / 输出位深 / 色彩格式 / 范围 / 饱和度
//   · 功耗：TGP 动态功耗实时开关 + 管理器状态
//   · 启动配置：OpenCore boot-args（混合输出、显示默认值、TGP、NVPCF、GPS、NMIntelFB）
//   · 3D 配置档：内置按应用配置档 + /Library/GPUBundles/nvmtl/nvrm610.conf 用户区
//   · 视频编码：HEVC 4:4:4（/usr/local/etc/nvencvt.conf）
//
//  实时 sysctl、OpenCore config.plist 和 /usr/local/etc/nvencvt.conf 都要 root，
//  helper 只读状态；写入全部走 DriverFeatureAdmin（osascript 管理员授权）。
//

import SwiftUI

struct DriverFeaturesView: View {
    @EnvironmentObject private var backend: BackendService
    @Environment(\.hideCardSubs) private var hideCardSubs

    @State private var loaded = false
    @State private var loading = false
    @State private var busy = false
    @State private var driverVersion: String?
    @State private var driverSupported: Bool?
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

    // 3D 配置档（nvrm610.conf 用户区）
    @State private var profilesConfExists = false
    @State private var profilesConfReadable = false
    @State private var profilesEnabled = true
    @State private var builtinProfiles: [DriverBuiltinProfile] = []
    @State private var userProfiles: [DriverUserProfile] = []
    @State private var newProfileKind = "bundle"
    @State private var newProfileSelector = ""
    @State private var newProfileKnob = ""
    @State private var newProfileValue = ""

    // HEVC 4:4:4
    @State private var hevcEnabled = false
    @State private var hevcExists = false
    @State private var hevcValid = false

    private let minimumDriverVersion = "3.4.7"

    private var bootPending: Bool {
        loaded && bootArgs.trimmingCharacters(in: .whitespacesAndNewlines)
            != bootCurrent.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var driverGateOpen: Bool { driverSupported ?? true }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let lastError {
                    errorBanner(lastError)
                }
                if driverSupported == false {
                    driverVersionBanner
                }
                VStack(alignment: .leading, spacing: 10) {
                    displayCard
                    hybridCard
                    powerCard
                    bootCard
                    profilesCard
                    hevcCard
                }
                .disabled(!driverGateOpen)
                .opacity(driverSupported == false ? 0.42 : 1)
            }
            .padding(16)
        }
        .environment(\.hideCardSubs, false)
        .pageToolbarHeader(title: "NVIDIA设置",
                           sub: "显示输出 · 混合输出 · 功耗 · 启动与排障 · 3D 配置档 · 视频编码",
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
                } else if driverSupported == false {
                    StatusPill(text: "驱动版本不足", color: Theme.amber, dot: true)
                } else if !runtimeAvailable && loaded {
                    StatusPill(text: "驱动接口离线", color: Theme.amber, dot: true)
                } else {
                    StatusPill(text: hybridLevel > 0 ? "混合输出 L\(hybridLevel)" : "混合输出关",
                               color: hybridLevel > 0 ? Theme.purple : Theme.blue, dot: true)
                    if bootPending {
                        StatusPill(text: "待重启生效", color: Theme.amber, dot: true)
                    }
                }
                SecondaryButton(title: "刷新", icon: "arrow.clockwise") {
                    checkDriverVersion()
                    Task { await refresh() }
                }
                .disabled(busy || loading || driverSupported == false)
            }
        }
        .toastOverlay()
        .onAppear {
            checkDriverVersion()
            if !loaded { Task { await refresh() } }
        }
    }

    // MARK: - 错误条

    private var driverVersionBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.amber)
            VStack(alignment: .leading, spacing: 3) {
                Text("需要 NVIDIA 驱动 \(minimumDriverVersion) 及以上版本")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Text(driverVersion.map {
                    "当前已安装 \($0)，升级驱动并重启后才能使用本页设置。"
                } ?? "未检测到 NVIDIA 驱动，安装 \(minimumDriverVersion) 及以上版本并重启后才能使用本页设置。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .skyMSInnerPanel(radius: Tile.radius)
    }

    private func checkDriverVersion() {
        let v = NvidiaUpdate.installedVersion()
        driverVersion = v
        driverSupported = v.map { NvidiaUpdate.isVersionAtLeast($0, minimum: minimumDriverVersion) } ?? false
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

    // MARK: - 显示输出

    private var displayCard: some View {
        Card(title: "显示输出", icon: "display", tint: Theme.blue,
             trailing: {
                 HStack(spacing: 4) {
                     Chip(text: "实时生效", color: Theme.green)
                     if bootPending {
                         Chip(text: "待重启", color: Theme.amber)
                     }
                 }
             }) {
            VStack(alignment: .leading, spacing: 8) {
                if loaded && !runtimeAvailable {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.amber)
                        Text("未检测到 NVIDIA 显示驱动运行时接口（debug.nvrmfb_*）；实时开关暂不可用，开机默认项仍可写入 OpenCore。")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .skyMSInnerPanel(radius: Tile.radius)
                }

                MiscToggleRow(title: "HDR10",
                              sub: "向支持 HDR 的显示器开启 HDR10 输出，立即生效",
                              on: $hdr,
                              action: {
                                  applyLiveBool(key: "debug.nvrmfb_hdr", value: hdr ? 1 : 0,
                                                label: "HDR10", on: hdr)
                              },
                              icon: "sun.max.fill", tint: Theme.amber)
                    .disabled(busy || !runtimeAvailable)

                MiscToggleRow(title: "10 位色深扫描",
                              sub: "每通道 10-bit 输出，减少颜色断层；需要显示器支持",
                              on: $tenbit,
                              action: {
                                  applyLiveBool(key: "debug.nvrmfb_tenbit", value: tenbit ? 1 : 0,
                                                label: "10 位色深", on: tenbit)
                              },
                              icon: "square.stack.3d.up.fill", tint: Theme.blue)
                    .disabled(busy || !runtimeAvailable)

                MiscToggleRow(title: "可变刷新率 VRR",
                              sub: "让刷新率跟随画面帧率变化，减少撕裂和卡顿",
                              on: $vrr,
                              action: {
                                  applyLiveBool(key: "debug.nvrmfb_vrr", value: vrr ? 1 : 0,
                                                label: "VRR", on: vrr)
                              },
                              icon: "waveform.path.ecg", tint: Theme.purple)
                    .disabled(busy || !runtimeAvailable)

                MiscToggleRow(title: "整数缩放",
                              sub: "把低分辨率画面按整数倍清晰放大",
                              on: $intscale,
                              action: {
                                  applyLiveBool(key: "debug.nvrmfb_intscale", value: intscale ? 1 : 0,
                                                label: "整数缩放", on: intscale)
                              },
                              note: "实验",
                              icon: "arrow.up.left.and.arrow.down.right", tint: Theme.green)
                    .disabled(busy || !runtimeAvailable)

                Divider().overlay(Theme.line)

                DriverOptionRow(title: "输出位深",
                                sub: "设置每通道输出位数；自动由显示器和线材协商",
                                icon: "circle.lefthalf.filled", tint: Theme.blue,
                                options: [(0, "自动"), (8, "8-bit"), (10, "10-bit"), (12, "12-bit")],
                                selection: $bpc,
                                disabled: busy || !runtimeAvailable) { v in
                    applyLiveColor(key: "debug.nvrmfb_color_bpc", value: v, label: "输出位深",
                                   toast: "输出位深已设为 \(bpcLabel(v))")
                }

                DriverOptionRow(title: "色彩格式",
                                sub: "选择色彩采样格式；自动通常即可，显示异常时再手动指定",
                                icon: "paintpalette.fill", tint: Theme.purple,
                                options: [(3, "自动"), (0, "RGB"), (1, "4:2:2"), (2, "4:4:4")],
                                selection: $colorFormat,
                                disabled: busy || !runtimeAvailable) { v in
                    applyLiveColor(key: "debug.nvrmfb_color_format", value: v, label: "色彩格式",
                                   toast: "色彩格式已设为 \(formatLabel(v))")
                }

                DriverOptionRow(title: "色彩范围",
                                sub: "Full 色彩更饱满，Limited 兼容部分显示器/电视；自动通常即可",
                                icon: "rectangle.portrait.and.arrow.right", tint: Theme.green,
                                options: [(0, "自动"), (1, "Full"), (2, "Limited")],
                                selection: $colorRange,
                                disabled: busy || !runtimeAvailable) { v in
                    applyLiveColor(key: "debug.nvrmfb_color_range", value: v, label: "色彩范围",
                                   toast: "色彩范围已设为 \(rangeLabel(v))")
                }

                DriverSliderRow(title: "饱和度增强",
                                sub: "降低到 -100% 为灰度，提高到 +100% 为两倍饱和度，0 为关闭",
                                icon: "drop.fill", tint: Theme.amber,
                                value: Binding(get: { vibranceDraft },
                                               set: { vibranceDraft = $0 }),
                                valueText: vibranceValueLabel(Int(vibranceDraft.rounded())),
                                disabled: busy || !runtimeAvailable) { editing in
                    guard !editing else { return }
                    let v = Int(vibranceDraft.rounded())
                    guard v != vibrance else { return }
                    applyLiveColor(key: "debug.nvrmfb_color_vibrance", value: v, label: "饱和度增强",
                                   toast: v == 0 ? "饱和度增强已关闭" : "饱和度增强已设为 \(vibranceValueLabel(v))")
                }

                Divider().overlay(Theme.line)

                HStack(spacing: 6) {
                    Text("开机默认显示")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                    Spacer(minLength: 4)
                    Text("重启后生效")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                }

                MiscToggleRow(title: "开机启用 HDR10",
                              sub: "开机默认开启 HDR10，重启生效",
                              on: $bootHdr,
                              action: { applyBootKV(key: "nvfbhdr", value: bootHdr ? "1" : nil,
                                                    label: "开机 HDR10") },
                              icon: "sun.max.fill", tint: Theme.amber)
                    .disabled(busy)

                MiscToggleRow(title: "开机启用 10 位色深",
                              sub: "开机默认开启 10 位色深，重启生效",
                              on: $bootTenbit,
                              action: { applyBootKV(key: "nvfb10bit", value: bootTenbit ? "1" : nil,
                                                    label: "开机 10 位色深") },
                              icon: "square.stack.3d.up.fill", tint: Theme.blue)
                    .disabled(busy)

                MiscToggleRow(title: "开机启用 VRR",
                              sub: "开机默认开启可变刷新率，重启生效",
                              on: $bootVrr,
                              action: { applyBootKV(key: "nvfbvrr", value: bootVrr ? "1" : nil,
                                                    label: "开机 VRR") },
                              icon: "waveform.path.ecg", tint: Theme.purple)
                    .disabled(busy)

                MiscToggleRow(title: "开机启用整数缩放",
                              sub: "开机默认开启整数缩放，重启生效",
                              on: $bootIntscale,
                              action: { applyBootKV(key: "nvfbintscale", value: bootIntscale ? "1" : nil,
                                                    label: "开机整数缩放") },
                              icon: "arrow.up.left.and.arrow.down.right", tint: Theme.green)
                    .disabled(busy)

                MiscToggleRow(title: "DSR 超采样桌面",
                              sub: "开机生成高于内屏物理分辨率的桌面，再由显示缩放输出，重启后生效",
                              on: $bootDsr,
                              action: { applyBootKV(key: "nvfbdsr", value: bootDsr ? "1" : nil,
                                                    label: "DSR 超采样桌面") },
                              note: "实验",
                              icon: "sparkles", tint: Theme.purple)
                    .disabled(busy)

                MiscToggleRow(title: "HiDPI 扩展桌面",
                              sub: "给高分屏提供更大工作区的缩放桌面，重启后生效",
                              on: $bootHidpi,
                              action: { applyBootKV(key: "nvfbhidpi", value: bootHidpi ? "1" : nil,
                                                    label: "HiDPI 扩展桌面") },
                              icon: "macwindow", tint: Theme.blue)
                    .disabled(busy)

                Text("上方实时项立即生效；重启后会回到下方开机默认值。开机项修改 OpenCore 启动配置，修改前会自动备份原配置。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardNote()
            }
        }
    }

    // MARK: - 混合输出与多屏

    private var hybridCard: some View {
        Card(title: "混合输出与多屏", icon: "rectangle.on.rectangle", tint: Theme.purple,
             trailing: {
                 StatusPill(text: bootPending ? "待重启生效" : "重启生效",
                            color: bootPending ? Theme.amber : Theme.dim, dot: true)
             }) {
            VStack(alignment: .leading, spacing: 8) {
                DriverOptionRow(title: "混合输出",
                                sub: "由 NVIDIA 渲染并把画面交给内屏显示；模式数字越大越接近 GPU 直接拷贝，重启后生效",
                                icon: "rectangle.on.rectangle", tint: Theme.purple,
                                options: [(0, "关闭"), (1, "复制"), (2, "导入"), (3, "自有缓冲"), (4, "拷贝引擎")],
                                selection: $hybridLevel,
                                disabled: busy) { v in
                    applyBootKV(key: "nmhybrid",
                                value: v == 0 ? nil : String(v),
                                label: v == 0 ? "关闭混合输出" : "混合输出 L\(v)")
                }

                DriverOptionRow(title: "多屏拼接",
                                sub: "把多台 NVIDIA 输出显示器拼成一个超宽桌面；序号按显示输出排列，重启后生效",
                                icon: "rectangle.split.2x1", tint: Theme.blue,
                                options: [(0, "关闭"), (3, "0+1"), (7, "0+1+2"), (15, "0–3"), (255, "全部")],
                                selection: $bootSurroundMask,
                                disabled: busy) { v in
                    applyBootKV(key: "nvfbsurround",
                                value: v == 0 ? nil : String(v),
                                label: "多屏拼接")
                }

                Text("以上选项写入 OpenCore 启动配置，重启后生效；修改前会自动备份原配置。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardNote()
            }
        }
    }

    // MARK: - 功耗

    private var powerCard: some View {
        Card(title: "功耗", icon: "bolt.fill", tint: Theme.amber,
             trailing: {
                 HStack(spacing: 4) {
                     Chip(text: "实时生效", color: Theme.green)
                     if bootPending {
                         Chip(text: "待重启", color: Theme.amber)
                     }
                 }
             }) {
            VStack(alignment: .leading, spacing: 8) {
                MiscToggleRow(title: "TGP 动态功耗",
                              sub: "插电时使用更高功耗上限，用电池时自动回到默认",
                              on: $tgpEnable,
                              action: {
                                  applyLiveBool(key: "debug.nvrm_tgp_enable", value: tgpEnable ? 1 : 0,
                                                label: "TGP", on: tgpEnable)
                              },
                              note: "电池侧未验证",
                              icon: "bolt.fill", tint: Theme.amber)
                    .disabled(busy || !tgpAvailable)

                if tgpAvailable {
                    HStack(spacing: 6) {
                        Chip(text: "模式 \(tgpStateLabel)", color: tgpStateColor)
                        Chip(text: "电源 \(tgpACLabel)", color: tgpAC == 1 ? Theme.blue : Theme.dim)
                        Chip(text: "已下发 \(tgpApplies ?? 0) 次", color: Theme.dim)
                        Chip(text: "状态 \(tgpLastStatus.map { String($0) } ?? "—")",
                             color: (tgpLastStatus ?? 0) == 0 ? Theme.green : Theme.amber)
                        Spacer(minLength: 0)
                    }
                } else {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.dim2)
                        Text("TGP 管理器未启动：请打开下方「开机功耗管理」里的「TGP 管理器」并重启。")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .skyMSInnerPanel(radius: Tile.radius)
                }

                Divider().overlay(Theme.line)

                HStack(spacing: 6) {
                    Text("开机功耗管理")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                    Spacer(minLength: 4)
                    Text("重启后生效")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                }

                MiscToggleRow(title: "TGP 管理器",
                              sub: "开机自动启动 TGP 动态功耗管理，重启生效",
                              on: $bootTgp,
                              action: { applyBootKV(key: "nvrmtgp", value: bootTgp ? "1" : nil,
                                                    label: "TGP 管理器") },
                              icon: "bolt.fill", tint: Theme.amber)
                    .disabled(busy)

                MiscToggleRow(title: "NVPCF 平台电源预算",
                              sub: "让显卡与 CPU 共享整机功耗预算，支持 Dynamic Boost，重启生效",
                              on: $bootNvpcf,
                              action: { applyBootKV(key: "nvrmnvpcf", value: bootNvpcf ? "1" : nil,
                                                    label: "NVPCF") },
                              icon: "battery.100", tint: Theme.green)
                    .disabled(busy)

                MiscToggleRow(title: "GPS 平台请求",
                              sub: "允许显卡响应平台的电源请求，配合整机功耗管理使用，重启生效",
                              on: $bootGps,
                              action: { applyBootKV(key: "nvrmgps", value: bootGps ? "1" : nil,
                                                    label: "GPS") },
                              icon: "antenna.radiowaves.left.and.right", tint: Theme.blue)
                    .disabled(busy)

                Text("实时开关只控制本次开机是否跟随电源切换；开机项写入 OpenCore 启动配置，重启后生效。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardNote()
            }
        }
    }

    // MARK: - 启动参数与排障

    private var bootCard: some View {
        Card(title: "启动参数与排障", icon: "power", tint: Theme.green,
             trailing: {
                 StatusPill(text: bootPending ? "待重启生效" : "重启生效",
                            color: bootPending ? Theme.amber : Theme.dim, dot: true)
             }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("当前启动参数")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                    Spacer(minLength: 4)
                    Chip(text: bootSource == "oc_config" ? "OpenCore 配置" : "当前 NVRAM",
                         color: bootSource == "oc_config" ? Theme.green : Theme.dim)
                }
                Text(bootArgs.isEmpty ? "（空）" : bootArgs)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .skyMSInnerPanel(radius: Tile.radius)

                MiscToggleRow(title: "禁用 NMIntelFB（排障）",
                              sub: "排障用：临时停用内屏显示驱动，正常使用不要开启",
                              on: $bootDisableIntel,
                              action: { applyBootFlag(token: "-nmintelfboff", on: bootDisableIntel,
                                                      label: "禁用 NMIntelFB") },
                              note: "排障",
                              icon: "wrench.and.screwdriver.fill", tint: Theme.amber)
                    .disabled(busy)

                Text("这里只放基础启动参数与排障项；功能开关已按显示、混合输出、功耗分区。修改前会自动备份 OpenCore 配置。RTD3 因已知冻屏问题暂不提供开关。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardNote()
            }
        }
    }

    // MARK: - 3D 配置档

    private func profileNotice(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.dim2)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .skyMSInnerPanel(radius: Tile.radius)
    }

    private func profileTextField(_ placeholder: String, text: Binding<String>, width: CGFloat? = nil) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(Theme.txt)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .frame(minWidth: 0, maxWidth: width ?? .infinity)
            .frame(width: width)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
            .disabled(busy || !profilesConfExists)
    }

    private var addProfileForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                Text("新增按应用配置")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.txt)
                Spacer(minLength: 4)
                Menu {
                    Button("显存放置：优先显存") {
                        newProfileKnob = "NVK_LOCAL_MAP_SYSMEM"; newProfileValue = "0"
                    }
                    Button("限制帧率到 60 帧") {
                        newProfileKnob = "NVMTL_FPS_LIMIT"; newProfileValue = "60"
                    }
                    Button("启用 MetalFX 原生档") {
                        newProfileKnob = "NVMTL_METALFX_NATIVE_PROFILE"; newProfileValue = "1"
                    }
                    Button("启用私有缓冲池") {
                        newProfileKnob = "NVMTL_PRIVATE_POOL"; newProfileValue = "1"
                    }
                    Button("启用图像池") {
                        newProfileKnob = "NVMTL_IMAGE_POOL"; newProfileValue = "1"
                    }
                    Button("预翻译着色器") {
                        newProfileKnob = "NVMTL_PRETRANSLATE"; newProfileValue = "1"
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("常用…")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.dim)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(busy || !profilesConfExists)
            }

            HStack(spacing: 6) {
                SegmentedPicker(options: [("bundle", "Bundle ID"), ("exe", "可执行文件")],
                                selection: $newProfileKind,
                                compact: true)
                    .frame(width: 150)
                    .disabled(busy || !profilesConfExists)
                profileTextField("应用 Bundle ID 或可执行文件名", text: $newProfileSelector)
            }

            HStack(spacing: 6) {
                profileTextField("功能选项", text: $newProfileKnob)
                Text("=")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.dim2)
                profileTextField("值（如 60）", text: $newProfileValue, width: 130)
                SecondaryButton(title: "添加", icon: "plus", tint: Theme.purple) {
                    applyAddProfile()
                }
                .disabled(busy || !profilesConfExists
                          || newProfileSelector.trimmingCharacters(in: .whitespaces).isEmpty
                          || newProfileKnob.trimmingCharacters(in: .whitespaces).isEmpty
                          || newProfileValue.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Text("Bundle 匹配该 ID 及其子 ID，可执行文件按进程名精确匹配；值不能含空格。写入后退出并重开目标应用生效。")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.dim2)
                .fixedSize(horizontal: false, vertical: true)
                .cardNote()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .skyMSInnerPanel(radius: Tile.radius)
    }

    private var profilesCard: some View {
        Card(title: "3D 配置档", icon: "cube.transparent", tint: Theme.purple,
             trailing: { Chip(text: "重启应用生效", color: Theme.dim) }) {
            VStack(alignment: .leading, spacing: 8) {
                MiscToggleRow(title: "按应用配置档",
                              sub: "为指定应用单独设置显存放置、帧率上限、MetalFX 等选项；关闭后全部不生效",
                              on: $profilesEnabled,
                              action: { applyProfilesEnabled() },
                              icon: "cube.transparent", tint: Theme.purple)
                    .disabled(busy || !profilesConfExists)

                if loaded && !profilesConfExists {
                    profileNotice("未找到 NVMTL 驱动配置文件；安装 NVMTL 驱动后可用。")
                } else if loaded && !profilesConfReadable {
                    profileNotice("配置文件存在但当前不可读，无法读取现有配置档；请检查文件权限。")
                }

                HStack(spacing: 6) {
                    Text("内置配置档")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                    Spacer(minLength: 4)
                    Chip(text: "\(builtinProfiles.count) 个", color: Theme.purple)
                }

                if builtinProfiles.isEmpty {
                    Text("未读取到内置配置档")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.dim2)
                } else {
                    ForEach(builtinProfiles) { profile in
                        DriverBuiltinProfileRow(profile: profile, enabled: profilesEnabled)
                    }
                }

                Divider().overlay(Theme.line)

                HStack(spacing: 6) {
                    Text("按应用自定义配置")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                    Spacer(minLength: 4)
                    Text("\(userProfiles.count) 项")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.dim2)
                }

                if userProfiles.isEmpty {
                    Text("暂无自定义项。可以在下方为一个应用单独设置显存放置、帧率上限、MetalFX 等驱动开关。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .skyMSInnerPanel(radius: Tile.radius)
                } else {
                    ForEach(userProfiles) { profile in
                        DriverUserProfileRow(profile: profile,
                                             disabled: busy || !profilesConfExists,
                                             onRemove: { applyRemoveProfile(profile) })
                    }
                }

                addProfileForm

                Text("配置写入驱动保留区，驱动更新后仍会保留；总开关关闭后内置档和自定义项都不生效。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardNote()
            }
        }
    }

    // MARK: - HEVC 4:4:4

    private var hevcCard: some View {
        Card(title: "视频编码", icon: "film.fill", tint: Theme.purple,
             trailing: { Chip(text: "重启应用生效", color: Theme.dim) }) {
            VStack(alignment: .leading, spacing: 8) {
                MiscToggleRow(title: "HEVC 4:4:4 编码",
                              sub: "让支持的应用使用 HEVC 4:4:4 编码，保留更完整的色彩信息",
                              on: $hevcEnabled,
                              action: { applyHEVC(on: hevcEnabled) },
                              note: "实验",
                              icon: "film.fill", tint: Theme.purple)
                    .disabled(busy)

                HStack(spacing: 6) {
                    Circle()
                        .fill(hevcEnabled ? Color.green : Theme.dim2)
                        .frame(width: 6, height: 6)
                    Text(hevcStatusText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }

                Text("修改后需要退出并重新打开视频应用才会生效；部分应用可能不支持该编码档位。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardNote()
            }
        }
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
        builtinProfiles = ((prof["builtin"] as? [[String: Any]]) ?? []).compactMap { item in
            guard let id = item["id"] as? String,
                  let name = item["name"] as? String,
                  let exe = item["exe"] as? String else { return nil }
            return DriverBuiltinProfile(id: id,
                                        name: name,
                                        exe: exe,
                                        bundlePrefix: (item["bundle_prefix"] as? String) ?? "",
                                        summary: (item["summary"] as? String) ?? "")
        }
        userProfiles = ((prof["user"] as? [[String: Any]]) ?? []).compactMap { item in
            guard let id = item["id"] as? String,
                  let kind = item["kind"] as? String,
                  let selector = item["selector"] as? String,
                  let knob = item["knob"] as? String,
                  let value = item["value"] as? String else { return nil }
            return DriverUserProfile(id: id, kind: kind, selector: selector, knob: knob, value: value)
        }

        let hevc = (d["hevc"] as? [String: Any]) ?? [:]
        hevcEnabled = (hevc["enabled"] as? Bool) ?? false
        hevcExists = (hevc["exists"] as? Bool) ?? false
        hevcValid = (hevc["valid"] as? Bool) ?? false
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

    private func applyHEVC(on: Bool) {
        guard !busy else { return }
        busy = true
        busyLabel = "正在写入 HEVC 配置…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.setHEVC444(on: on)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    showToast(on ? "已打开 HEVC 4:4:4" : "已关闭 HEVC 4:4:4")
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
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

    private func applyAddProfile() {
        guard !busy else { return }
        let kind = newProfileKind
        let selector = newProfileSelector.trimmingCharacters(in: .whitespacesAndNewlines)
        let knob = newProfileKnob.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = newProfileValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let reason = NativeDriverFeatures.validateUserProfile(kind: kind, selector: selector, knob: knob, value: value) {
            lastError = reason
            showToast("失败：\(reason)")
            return
        }
        busy = true
        busyLabel = "正在写入按应用配置…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.setUserProfile(kind: kind, selector: selector, knob: knob, value: value)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    newProfileKnob = ""
                    newProfileValue = ""
                    showToast("已添加 \(selector) · \(knob)=\(value)")
                } else {
                    lastError = r.failureReason
                    showToast("失败：\(r.failureReason)")
                }
                Task { await refreshAfterAction() }
            }
        }
    }

    private func applyRemoveProfile(_ profile: DriverUserProfile) {
        guard !busy else { return }
        busy = true
        busyLabel = "正在移除按应用配置…"
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.removeUserProfile(kind: profile.kind,
                                                         selector: profile.selector,
                                                         knob: profile.knob)
            DispatchQueue.main.async {
                busy = false
                if r.ok {
                    showToast("已移除 \(profile.selector) · \(profile.knob)")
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
    private var hevcStatusText: String {
        if hevcEnabled { return "当前已启用 HEVC 4:4:4 编码" }
        if hevcExists && !hevcValid { return "配置文件权限异常，驱动不会启用该功能" }
        return "当前已关闭"
    }
}

// MARK: - 页面内的选项 / 滑块行（沿用 MiscToggleRow 的图标块 + 内层面板样式）

private struct DriverOptionRow<T: Equatable>: View {
    let title: String
    let sub: String
    let icon: String
    let tint: Color
    let options: [(T, String)]
    @Binding var selection: T
    let disabled: Bool
    let onChange: (T) -> Void
    @Environment(\.hideCardSubs) private var hideCardSubs

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(0.16))
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.txt)
                if !hideCardSubs && !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            SegmentedPicker(options: options,
                            selection: Binding(get: { selection },
                                               set: { v in
                                                   guard !disabled else { return }
                                                   selection = v
                                                   onChange(v)
                                               }),
                            compact: true)
                .frame(maxWidth: 360)
                .disabled(disabled)
                .opacity(disabled ? 0.55 : 1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .skyMSInnerPanel(radius: Tile.radius)
    }
}

private struct DriverSliderRow: View {
    let title: String
    let sub: String
    let icon: String
    let tint: Color
    @Binding var value: Double
    let valueText: String
    let disabled: Bool
    let onEditingChanged: (Bool) -> Void
    @Environment(\.hideCardSubs) private var hideCardSubs

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(0.16))
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.txt)
                if !hideCardSubs && !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            Text(valueText)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.dim)
                .frame(width: 48, alignment: .trailing)
            Slider(value: $value, in: -100...100, step: 1) { editing in
                onEditingChanged(editing)
            }
            .frame(width: 170)
            .disabled(disabled)
            .opacity(disabled ? 0.55 : 1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .skyMSInnerPanel(radius: Tile.radius)
    }
}

// MARK: - 3D 配置档行

private struct DriverBuiltinProfile: Identifiable {
    let id: String
    let name: String
    let exe: String
    let bundlePrefix: String
    let summary: String
}

private struct DriverUserProfile: Identifiable {
    let id: String
    let kind: String
    let selector: String
    let knob: String
    let value: String
}

private struct DriverBuiltinProfileRow: View {
    let profile: DriverBuiltinProfile
    let enabled: Bool
    @Environment(\.hideCardSubs) private var hideCardSubs

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Theme.purple.opacity(0.16))
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.purple)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.txt)
                    Chip(text: profile.exe, color: Theme.dim)
                    Spacer(minLength: 4)
                    Chip(text: enabled ? "已启用" : "总开关关闭",
                         color: enabled ? Theme.green : Theme.dim)
                }
                if !hideCardSubs && !profile.summary.isEmpty {
                    Text(profile.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.dim2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !hideCardSubs && !profile.bundlePrefix.isEmpty {
                    Text("Bundle 前缀：\(profile.bundlePrefix)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .skyMSInnerPanel(radius: Tile.radius)
    }
}

private struct DriverUserProfileRow: View {
    let profile: DriverUserProfile
    let disabled: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(profile.kind == "bundle" ? "Bundle" : "可执行")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(profile.kind == "bundle" ? Theme.purple : Theme.blue)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((profile.kind == "bundle" ? Theme.purple : Theme.blue).opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.selector)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(profile.knob)=\(profile.value)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Button(action: onRemove) {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.amber)
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
            .help("移除这条按应用配置")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .skyMSInnerPanel(radius: Tile.radius)
    }
}
