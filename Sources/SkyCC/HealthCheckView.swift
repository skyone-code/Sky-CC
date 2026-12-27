//
//  HealthCheckView.swift
//  「体检中心」页：三线体检（NativeVT / NVDEC / CUDA）的展示层。
//
//  数据层在 HealthCheckEngine.swift；方案与四态语义见 docs/体检中心方案.md。
//  结构（2026-12-11 设计稿定稿）：
//    PageHeader（标题 + 开始体检/导出报告）
//    总览行：进度环 + 四态统计（pass/fail 计分；未启用/不适用只计数不计红）
//    NativeVT 卡（全宽）
//    NVDEC + CUDA 双列（NVDEC 有 GPU 身份条；CUDA 顶部四宫格指标）
//    底栏：本轮统计 / 零提权声明 / 上次体检时间
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 行内降噪文字态：只有「未启用/不适用」配文字（其余由状态点表达）。
/// 文件级函数——CheckRow 是嵌套类型，够不到 HealthCheckView 的实例方法。
fileprivate func hcStateText(_ s: CheckState) -> String? {
    switch s {
    case .notEnabled: return "未启用"
    case .notApplicable: return "不适用"
    default: return nil
    }
}

struct HealthCheckView: View {
    @ObservedObject private var engine = HealthCheckEngine.shared

    @State private var expanded: Set<String> = []   // 展开明细的 item id
    // 驱动组件卡（2026-12-11 从原 NVIDIA/网卡两个驱动页移入）：实时状态展示，不计分
    @State private var nvidiaComps: [NvidiaUpdate.Component] = []
    @State private var networkComps: [String: NvidiaUpdate.Component] = [:]
    @State private var nvidiaGate: NvidiaGateState = .ready

    var body: some View {
        PageScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                overviewRow
                if PlatformSupport.isX15Arc {
                    // X15 Arc 无 NVIDIA 独显：只保留核显 NativeVT 与无线生态，
                    // 后期做 Arc 适配时再换成 Arc 相关卡片。
                    vtCard
                } else {
                    // 设计稿定稿：核显（NativeVT）与独显（NVDEC）并列，CUDA 单独一列全宽。
                    // 无 N 卡或驱动版本不足时 NVDEC / CUDA 卡保留占位，置灰并覆盖提示。
                    EqualHeightHStack(spacing: 10) {
                        vtCard
                        nvdecCard
                    }
                    cudaCard
                }
                wirelessCard
                driverComponentsCard
                footer
            }
            .padding(16)
        }
        .pageToolbarHeader(title: "体检中心",
                           sub: PlatformSupport.isX15Arc
                                ? "NativeVT / 无线生态 / 驱动组件 · 全程用户域零提权"
                                : "NativeVT / NVDEC / CUDA / 无线生态 / 驱动组件 · 全程用户域零提权",
                           icon: "stethoscope") {
            headerButtons
        }
        .onAppear {
            nvidiaGate = NvidiaGate.state()
            refreshDriverComponents()
            // 首次打开（无缓存）自动跑一轮；有缓存先展示缓存，等手动重新体检
            if engine.lastRun == nil { engine.startRun() }
        }
    }

    // MARK: 驱动组件卡（原 NVIDIA/网卡驱动页的状态卡移入；实时状态展示，不参与体检计分）

    private func refreshDriverComponents() {
        // 2026-12-18 性能：NvidiaUpdate.components() 首次会同步跑
        // `/usr/bin/kmutil showloaded` 并 waitUntilExit，之前放在 onAppear 主线程里，
        // 切到体检中心时会被这条命令卡住一截。改到后台任务里读，读完整批回主线程更新。
        Task.detached(priority: .userInitiated) {
            let nv = PlatformSupport.isX15Arc ? [] : NvidiaUpdate.components()
            let net: [String: NvidiaUpdate.Component] = Dictionary(
                uniqueKeysWithValues: NetworkUpdate.specs.compactMap { spec in
                    NetworkUpdate.component(spec).map { (spec.id, $0) }
                }
            )
            await MainActor.run {
                nvidiaComps = nv
                networkComps = net
            }
        }
    }

    /// 单行组件：状态点 + 名称 (+bundleID) + 版本 + 状态签（与原驱动页同一套样式）
    private func compRow(_ name: String, bundleID: String?, version: String,
                         loaded: Bool, present: Bool) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(loaded ? Theme.green : (present ? Theme.amber : Theme.dim2))
                .frame(width: 7, height: 7)
            Text(name)
                .font(.system(size: 12, weight: .medium).monospaced())
            if let bundleID {
                Text(bundleID)
                    .font(.system(size: 10).monospaced())
                    .foregroundStyle(Theme.dim)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(version)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.txt)
                .textSelection(.enabled)
            Chip(text: loaded ? "已加载" : (present ? "未加载" : "缺失"),
                 color: loaded ? Theme.green : (present ? Theme.amber : Theme.dim2))
        }
        .padding(.vertical, 6)
    }

    private var driverComponentsCard: some View {
        Card(title: "驱动组件", icon: "shippingbox.fill", tint: SkyCCMTheme.accent, contentPadding: 12, trailing: {
            Text(PlatformSupport.isX15Arc ? "网卡 · 实时状态（不计分）" : "NVIDIA + 网卡 · 实时状态（不计分）")
                .font(.system(size: 10)).foregroundStyle(Theme.dim2)
        }) {
            VStack(alignment: .leading, spacing: 0) {
                // —— NVIDIA 组：只列驱动组件条目（2026-11-23 用户定：设备/遥测行去掉，
                //    显卡身份已在各体检卡与驱动页显示，不在这里重复）——
                if !PlatformSupport.isX15Arc {
                    Text("NVIDIA")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                        .padding(.bottom, 2)
                    if nvidiaComps.isEmpty {
                        Text("未检测到 NVIDIA 组件（驱动未安装时这里为空）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.dim)
                            .padding(.vertical, 6)
                    }
                    ForEach(nvidiaComps) { item in
                        compRow(item.name, bundleID: item.bundleID, version: item.version,
                                loaded: item.loaded, present: item.present)
                        if item.id != nvidiaComps.last?.id { Divider().opacity(0.5) }
                    }
                }

                // —— 网卡组：四个 kext（AirportItlwm / BlueToolFixup / IntelBT*）——
                Text("网卡")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.dim2)
                    .padding(.top, PlatformSupport.isX15Arc ? 0 : 10).padding(.bottom, 2)
                let rows = NetworkUpdate.specs.compactMap { spec in
                    networkComps[spec.id].map { (spec, $0) }
                }
                ForEach(Array(rows.enumerated()), id: \.element.0.id) { index, pair in
                    if index > 0 { Divider().opacity(0.5) }
                    let item = pair.1
                    compRow(item.name, bundleID: nil, version: item.version,
                            loaded: item.loaded, present: item.present)
                }
                if rows.isEmpty {
                    Text("没有在本机找到这四个 kext（未加载且 ESP 未挂载）")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.dim)
                }
            }
        }
    }

    // MARK: 头部按钮

    private var headerButtons: some View {
        HStack(spacing: 8) {
            Button {
                exportReport()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                    Text("导出报告")
                }
            }
            .buttonStyle(SkyMSLookSecondaryButtonStyle())
            .disabled(engine.running || engine.cards.allSatisfy { $0.items.allSatisfy { $0.state == .pending } })
            .help("导出纯文本报告（含机器标识与逐项结果），方便贴群求助")

            Button {
                expanded = []
                engine.startRun()
            } label: {
                HStack(spacing: 6) {
                    if engine.running {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: "stethoscope")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(engine.running ? "体检中…" : "开始体检")
                }
            }
            .buttonStyle(SkyMSLookPrimaryButtonStyle())
            .disabled(engine.running)
            .help(PlatformSupport.isX15Arc
                  ? "跑一轮体检（VT 探测 + 无线生态）"
                  : "跑一轮三线体检（VT 探测 + NVDEC 会话 + CUDA 四层）")
        }
    }

    // MARK: 总览行（进度环 + 四态统计）

    private var overviewRow: some View {
        HStack(spacing: 14) {
            ring
            VStack(alignment: .leading, spacing: 6) {
                Text(overallText)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(overallColor)
                statChips
                    .help(statLine)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                if let ran = engine.lastRun {
                    Text("上次体检：\(HealthChecks.fmt.string(from: ran))")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
                }
                Text("通过 / 失败 计入健康度；未启用、不适用不计红")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassCardSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    /// 四态统计胶囊（与概览/性能页的新卡片语言一致；未启用/不适用只计数不计红）
    private var statCounts: [(String, Int, Color)] {
        var c: [CheckState: Int] = [:]
        for card in engine.cards { for it in card.items { c[it.state, default: 0] += 1 } }
        var out: [(String, Int, Color)] = []
        if let n = c[.pass], n > 0 { out.append(("通过", n, Theme.green)) }
        if let n = c[.fail], n > 0 { out.append(("失败", n, Theme.red)) }
        if let n = c[.notEnabled], n > 0 { out.append(("未启用", n, Theme.amber)) }
        if let n = c[.notApplicable], n > 0 { out.append(("不适用", n, Theme.dim2)) }
        if let n = c[.info], n > 0 { out.append(("信息", n, Theme.dim2)) }
        if let n = c[.skipped], n > 0 { out.append(("跳过", n, Theme.dim2)) }
        if let n = c[.pending], n > 0 { out.append(("待检", n, Theme.dim2)) }
        return out
    }

    private var statChips: some View {
        let counts = statCounts
        return HStack(spacing: 6) {
            if counts.isEmpty {
                Text("—").font(.system(size: 10.5)).foregroundStyle(Theme.dim2)
            } else {
                ForEach(Array(counts.enumerated()), id: \.offset) { _, entry in
                    Text("\(entry.1) \(entry.0)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(entry.2)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(entry.2.opacity(0.14)))
                        .overlay(Capsule().strokeBorder(entry.2.opacity(0.28), lineWidth: 0.8))
                }
            }
        }
    }

    private var ring: some View {
        let (scoredPass, scoredAll) = scored()
        let frac = scoredAll > 0 ? Double(scoredPass) / Double(scoredAll) : 0
        let color: Color = engine.running ? Theme.blue
            : (scoredAll == 0 ? Theme.dim2 : (scoredPass == scoredAll ? Theme.green : Theme.red))
        return ZStack {
            Circle().stroke(Theme.barBg, lineWidth: 6)
            if !engine.running {
                Circle().trim(from: 0, to: frac)
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: frac)
            }
            if engine.running {
                ProgressView().controlSize(.regular)
            } else if scoredAll == 0 {
                Image(systemName: "stethoscope")
                    .font(.system(size: 14)).foregroundStyle(Theme.dim2)
            } else {
                Image(systemName: scoredPass == scoredAll ? "checkmark" : "exclamationmark")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(color)
            }
        }
        .frame(width: 44, height: 44)
    }

    private var overallText: String {
        if engine.running { return "体检进行中…" }
        let (p, all) = scored()
        if all == 0 { return "尚未体检" }
        let f = all - p
        return p == all ? "全部通过（\(all) 项计分检测）" : "\(f) 项失败 · \(p)/\(all) 通过"
    }

    private var overallColor: Color {
        if engine.running { return Theme.blue }
        let (p, all) = scored()
        if all == 0 { return Theme.dim }
        return p == all ? Theme.green : Theme.red
    }

    private var statLine: String {
        var c: [CheckState: Int] = [:]
        for card in engine.cards { for it in card.items { c[it.state, default: 0] += 1 } }
        var parts: [String] = []
        if let n = c[.pass], n > 0 { parts.append("\(n) 通过") }
        if let n = c[.fail], n > 0 { parts.append("\(n) 失败") }
        if let n = c[.notEnabled], n > 0 { parts.append("\(n) 未启用") }
        if let n = c[.notApplicable], n > 0 { parts.append("\(n) 不适用") }
        if let n = c[.info], n > 0 { parts.append("\(n) 信息") }
        if let n = c[.skipped], n > 0 { parts.append("\(n) 跳过") }
        if let n = c[.pending], n > 0 { parts.append("\(n) 待检") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// 计分项：通过 / (通过+失败)
    private func scored() -> (Int, Int) {
        var p = 0, all = 0
        for card in engine.cards {
            for it in card.items where it.state.scored {
                all += 1
                if it.state == .pass { p += 1 }
            }
        }
        return (p, all)
    }

    // MARK: 通用卡壳 + 行

    /// 状态点：16px 圆点，文字态只给「未启用/不适用」（降噪，设计稿定）
    private struct StateDot: View {
        let state: CheckState
        var body: some View {
            switch state {
            case .pass:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13)).foregroundStyle(Theme.green)
            case .fail:
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13)).foregroundStyle(Theme.red)
            case .notEnabled:
                Image(systemName: "circle.fill")
                    .font(.system(size: 11)).foregroundStyle(Theme.amber)
            case .notApplicable:
                Image(systemName: "minus.circle")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim2)
            case .info:
                Image(systemName: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(Theme.dim2)
            case .running:
                ProgressView().controlSize(.mini).frame(width: 14, height: 14)
            case .pending:
                Image(systemName: "circle")
                    .font(.system(size: 10)).foregroundStyle(Theme.dim2)
            case .skipped:
                Image(systemName: "chevron.down.circle")
                    .font(.system(size: 11)).foregroundStyle(Theme.dim2.opacity(0.6))
            }
        }
    }


    private struct CheckRow: View {
        let item: CheckItem
        @Binding var expanded: Set<String>

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    StateDot(state: item.state)
                    Text(item.name)
                        .font(.system(size: 12))
                        .foregroundStyle(item.state == .fail ? Theme.txt : Theme.dim)
                    if let t = hcStateText(item.state) {
                        Text(t).font(.system(size: 10)).foregroundStyle(Theme.dim2)
                    }
                    Spacer(minLength: 4)
                    if let e = item.elapsed {
                        Text(String(format: "%.1fs", e))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(Theme.dim2)
                    }
                    if !item.detail.isEmpty {
                        Image(systemName: expanded.contains(item.id) ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Theme.dim2)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !item.detail.isEmpty else { return }
                    withAnimation(.easeOut(duration: 0.15)) { toggle() }
                }
                if expanded.contains(item.id) && !item.detail.isEmpty {
                    Text(item.detail)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .skyMSInnerPanel(radius: Tile.panelRadius)
                }
            }
            .padding(.vertical, 5)
        }

        private func toggle() {
            if expanded.contains(item.id) { expanded.remove(item.id) } else { expanded.insert(item.id) }
        }
    }

    /// 设备身份条（muted 底 + mono，归属突出）
    private func deviceBar(_ text: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.dim)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .skyMSInnerPanel(radius: Tile.panelRadius)
        .overlay(RoundedRectangle(cornerRadius: Tile.panelRadius, style: .continuous)
            .strokeBorder(tint.opacity(0.25), lineWidth: 0.8))
    }

    // MARK: NativeVT 卡（全宽）

    private var vtCard: some View {
        cardShell("nativevt") { card in
            VStack(alignment: .leading, spacing: 7) {
                if let d = card.deviceInfo {
                    deviceBar(d, tint: Theme.blue)
                }
                ForEach(Array(card.items.enumerated()), id: \.element.id) { idx, item in
                    CheckRow(item: item, expanded: $expanded)
                    if idx < card.items.count - 1 {
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                    }
                }
            }
        }
    }

    // MARK: NVDEC 卡

    private var nvdecCard: some View {
        ZStack {
            cardShell("nvdec") { card in
                VStack(alignment: .leading, spacing: 8) {
                    if let d = card.deviceInfo {
                        deviceBar(d, tint: Theme.green)
                    }
                    // GPU 前提是引擎内部判定项（设备条已展示 GPU 身份），不在卡上显示
                    let rows = card.items.filter { $0.id != "nvdec.gpu" }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, item in
                        CheckRow(item: item, expanded: $expanded)
                        if idx < rows.count - 1 {
                            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                        }
                    }
                }
            }
            .disabled(!nvidiaGate.isReady)
            .opacity(nvidiaGate.isReady ? 1 : 0.42)

            if !nvidiaGate.isReady {
                NvidiaGateOverlay(state: nvidiaGate, compact: true)
                    .frame(maxWidth: 360)
                    .padding(12)
            }
        }
    }

    // MARK: CUDA 卡（四宫格指标 + 行）

    private var cudaCard: some View {
        ZStack {
            cardShell("cuda") { card in
                VStack(alignment: .leading, spacing: 8) {
                    if let d = card.deviceInfo {
                        deviceBar(d, tint: Theme.cyan)
                    }
                    cudaTiles(card)
                }
            }
            .disabled(!nvidiaGate.isReady)
            .opacity(nvidiaGate.isReady ? 1 : 0.42)

            if !nvidiaGate.isReady {
                NvidiaGateOverlay(state: nvidiaGate, compact: true)
                    .frame(maxWidth: 420)
                    .padding(12)
            }
        }
    }

    /// CUDA 四宫格：环境 / 算力 / 冒烟 / NVRM（设计稿定稿；全宽一列排四格）。
    /// 点格子在该格内展开明细（不再堆在卡片底部）。
    private func cudaTiles(_ card: CheckCard) -> some View {
        let l1 = item(card, "cuda.l1")
        let l2 = item(card, "cuda.l2")
        let l3 = item(card, "cuda.l3")
        let l4 = item(card, "cuda.l4")
        // 格子顶对齐：某格展开变高时，其余格子保持在行顶，不跟着悬到中间
        return LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading),
                                   GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], spacing: 8) {
            tile(id: "cuda.l1", label: "环境", value: tileSHA(l1), detail: l1?.detail ?? "", item: l1)
            tile(id: "cuda.l2", label: "算力", value: tileCC(l2), detail: l2?.detail ?? "", item: l2)
            tile(id: "cuda.l3", label: "库冒烟", value: tileSmoke(l3), detail: l3?.detail ?? "", item: l3)
            tile(id: "cuda.l4", label: "NVRM", value: tileNVRM(l4), detail: l4?.detail ?? "", item: l4)
        }
    }

    private func item(_ card: CheckCard, _ id: String) -> CheckItem? {
        card.items.first { $0.id == id }
    }

    private func tileSHA(_ it: CheckItem?) -> String {
        guard let d = it?.detail else { return "—" }
        // 有校验清单：显示"94/94"；无清单：显示"94 个"
        if let r = d.range(of: #"\d+/\d+"#, options: .regularExpression) {
            return String(d[r])
        }
        if let r = d.range(of: #"\d+ 个计算内核文件"#, options: .regularExpression) {
            return String(d[r]).replacingOccurrences(of: " 个计算内核文件", with: " 个")
        }
        return it?.state == .pass ? "齐备" : "—"
    }

    private func tileCC(_ it: CheckItem?) -> String {
        guard let d = it?.detail,
              let r = d.range(of: #"算力 (\d+\.\d+)"#, options: .regularExpression)
        else { return "—" }
        return "CC " + (d[r].split(separator: " ").last.map(String.init) ?? "")
    }

    private func tileSmoke(_ it: CheckItem?) -> String {
        guard let d = it?.detail,
              let r = d.range(of: #"通过 (\d+)/(\d+)"#, options: .regularExpression)
        else { return "—" }
        return String(d[r]).replacingOccurrences(of: "通过 ", with: "")
    }

    private func tileNVRM(_ it: CheckItem?) -> String {
        guard let d = it?.detail,
              let line = d.split(separator: "\n").first(where: { $0.contains("NVRM 版本") })
        else { return "—" }
        let v = line.replacingOccurrences(of: "NVRM 版本：", with: "").trimmingCharacters(in: .whitespaces)
        return v.count > 18 ? String(v.prefix(16)) + "…" : v
    }

    private func tile(id: String, label: String, value: String, detail: String,
                      item: CheckItem?) -> some View {
        let state = item?.state ?? .pending
        let hasDetail = !detail.isEmpty
        let isExpanded = hasDetail && expanded.contains(id)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                StateDot(state: state)
                Text(label).font(.system(size: 10)).foregroundStyle(Theme.dim2)
                Spacer(minLength: 0)
                if hasDetail {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                }
            }
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.txt)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .truncationMode(.tail)
            // 明细在当前块内展开（2026-12-11 用户定：不是全堆在卡片最下方）
            if isExpanded {
                Text(detail)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .skyMSInnerPanel(radius: Tile.panelRadius)
        .overlay(RoundedRectangle(cornerRadius: Tile.panelRadius, style: .continuous)
            .strokeBorder(isExpanded ? SkyCCMTheme.accent.opacity(0.45) : .clear, lineWidth: 0.8))
        .contentShape(Rectangle())
        .onTapGesture {
            guard hasDetail else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                if isExpanded { expanded.remove(id) } else { expanded.insert(id) }
            }
        }
    }

    // MARK: 无线生态卡（Next：结构化链路摘要 + 统一对齐的 2×2 状态格）

    private struct WFMetric { let caption: String; let value: String; let tint: Color? }

    private func wfStateColor(_ state: CheckState) -> Color {
        switch state {
        case .pass: return Theme.green
        case .fail: return Theme.red
        case .notEnabled: return Theme.amber
        case .info: return Theme.cyan
        default: return Theme.dim2
        }
    }

    private func wfValueText(_ item: CheckItem?) -> String {
        guard let item, item.state != .pending else { return "等待体检" }
        return firstLine(item.detail, fallback: "—")
    }

    /// 把引擎的链路摘要（Status/PHY Mode/Channel/Transmit Rate 用 · 连接）拆成等宽指标，
    /// 原摘要只放在 `.help` 与展开明细里；解析不到就退回整句状态，不让布局失衡。
    private func parseWFLink(_ item: CheckItem?) -> [WFMetric] {
        guard let item, item.state != .pending else {
            return [
                WFMetric(caption: "状态", value: "待检", tint: Theme.dim2),
                WFMetric(caption: "PHY 模式", value: "—", tint: Theme.dim2),
                WFMetric(caption: "信道", value: "—", tint: Theme.dim2),
                WFMetric(caption: "频段", value: "—", tint: Theme.dim2),
                WFMetric(caption: "速率", value: "—", tint: Theme.dim2),
            ]
        }
        let line = firstLine(item.detail, fallback: "—")
        var status = "—", phy = "—", channel = "—", band = "—", rate = "—"
        var parsed = false
        for seg in line.components(separatedBy: " · ") {
            guard let r = seg.range(of: ":") else { continue }
            let k = seg[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            var v = seg[r.upperBound...].trimmingCharacters(in: .whitespaces)
            switch k {
            case "Status":
                parsed = true
                if v == "Connected" { v = "已连接" }
                else if v.contains("Not Associated") { v = "未连接" }
                status = v
            case "PHY Mode":
                parsed = true; phy = v
            case "Channel":
                parsed = true
                if let lp = v.firstIndex(of: "("), let rp = v.lastIndex(of: ")"), lp < rp {
                    channel = String(v[..<lp]).trimmingCharacters(in: .whitespaces)
                    band = String(v[v.index(after: lp)..<rp])
                        .replacingOccurrences(of: ",", with: " ·")
                        .replacingOccurrences(of: "  ", with: " ")
                        .trimmingCharacters(in: .whitespaces)
                } else {
                    channel = v
                }
            case "Transmit Rate":
                parsed = true; rate = v
                if Double(v) != nil { rate += " Mbps" }
            default:
                break
            }
        }
        if !parsed { status = line }
        let statusTint: Color = (status == "已连接" || status == "Connected") ? Theme.green : Theme.dim
        return [
            WFMetric(caption: "状态", value: status, tint: statusTint),
            WFMetric(caption: "PHY 模式", value: phy, tint: nil),
            WFMetric(caption: "信道", value: channel, tint: nil),
            WFMetric(caption: "频段", value: band, tint: nil),
            WFMetric(caption: "速率", value: rate, tint: nil),
        ]
    }

    private func wfMetricCell(_ m: WFMetric) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(m.caption)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Theme.dim2)
                .lineLimit(1)
            Text(m.value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(m.tint ?? Theme.txt)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggleWFItem(_ id: String) {
        withAnimation(.easeOut(duration: 0.15)) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    /// Wi-Fi 链路：整条全宽的摘要条，5 个等宽指标基线对齐，不再挤在半个 tile 里换行。
    private func wirelessLinkHero(_ it: CheckItem?) -> some View {
        let state = it?.state ?? .pending
        let hasDetail = !(it?.detail.isEmpty ?? true) && !detailRemainder(it?.detail ?? "").isEmpty
        let isExpanded = hasDetail && expanded.contains("wf.link")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.cyan.opacity(0.16))
                    Image(systemName: "wifi")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.cyan)
                }.frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(it?.name ?? "Wi-Fi 链路")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.txt)
                    Text(state == .pending ? "等待体检" : "实时链路摘要")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.dim2)
                }
                Spacer(minLength: 4)
                if hasDetail {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                }
            }
            HStack(alignment: .center, spacing: 0) {
                ForEach(Array(parseWFLink(it).enumerated()), id: \.offset) { i, m in
                    if i > 0 {
                        Rectangle().fill(Color.primary.opacity(0.09))
                            .frame(width: 1, height: 27)
                            .padding(.horizontal, 9)
                    }
                    wfMetricCell(m)
                }
            }
            .padding(.top, 2)
            if isExpanded {
                Text(detailRemainder(it?.detail ?? ""))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .skyMSInnerPanel(radius: Tile.panelRadius)
        .overlay(RoundedRectangle(cornerRadius: Tile.panelRadius, style: .continuous)
            .strokeBorder(isExpanded ? SkyCCMTheme.accent.opacity(0.45) : .clear, lineWidth: 0.8))
        .contentShape(Rectangle())
        .onTapGesture { guard hasDetail else { return }; toggleWFItem("wf.link") }
        .help(it?.detail ?? "")
    }

    /// Wi-Fi 驱动在位：全宽单行条（与 2×2 状态格同一套图标/内距）。
    private func wirelessDriverRow(_ it: CheckItem?) -> some View {
        let state = it?.state ?? .pending
        let hasDetail = !(it?.detail.isEmpty ?? true) && !detailRemainder(it?.detail ?? "").isEmpty
        let isExpanded = hasDetail && expanded.contains(it?.id ?? "wf.driver")
        let tint = wfStateColor(state)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.16))
                    Image(systemName: "wifi")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                }.frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(it?.name ?? "Wi-Fi 驱动在位")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                    Text(wfValueText(it))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(state == .pending ? Theme.dim2 : Theme.txt)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if hasDetail {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                }
            }
            if isExpanded {
                Text(detailRemainder(it?.detail ?? ""))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .skyMSInnerPanel(radius: Tile.panelRadius)
        .overlay(RoundedRectangle(cornerRadius: Tile.panelRadius, style: .continuous)
            .strokeBorder(isExpanded ? SkyCCMTheme.accent.opacity(0.45) : .clear, lineWidth: 0.8))
        .contentShape(Rectangle())
        .onTapGesture {
            guard hasDetail else { return }
            toggleWFItem(it?.id ?? "wf.driver")
        }
    }

    /// 统一尺寸的状态格：图标、标题、摘要起始位置与行高全部固定，四格 2×2 严格对齐。
    private func wirelessStatTile(_ it: CheckItem?, icon: String) -> some View {
        let state = it?.state ?? .pending
        let id = it?.id ?? ""
        let hasDetail = !(it?.detail.isEmpty ?? true) && !detailRemainder(it?.detail ?? "").isEmpty
        let isExpanded = hasDetail && expanded.contains(id)
        let tint = wfStateColor(state)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                IconGlyph(icon: icon, tint: tint, size: 26, strength: 0.14)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(it?.name ?? "")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.dim2)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if hasDetail {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Theme.dim2)
                        }
                    }
                    Text(wfValueText(it))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(state == .pending ? Theme.dim2 : Theme.txt)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if isExpanded {
                Text(detailRemainder(it?.detail ?? ""))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
        .tileShell(v: 9)
        .overlay(RoundedRectangle(cornerRadius: Tile.radius, style: .continuous)
            .strokeBorder(isExpanded ? SkyCCMTheme.accent.opacity(0.45) : .clear, lineWidth: 0.8))
        .contentShape(Rectangle())
        .onTapGesture {
            guard hasDetail else { return }
            toggleWFItem(id)
        }
    }

    private var wirelessCard: some View {
        cardShell("wireless") { card in
            let link = item(card, "wf.link")
            let driver = item(card, "wf.driver")
            let bt = item(card, "bt.fw")
            let awdl = item(card, "wf.awdl")
            let airdrop = item(card, "wf.airdrop")
            let handoff = item(card, "handoff.preq")
            VStack(alignment: .leading, spacing: 8) {
                if let d = card.deviceInfo {
                    deviceBar(d, tint: Theme.cyan)
                }
                wirelessLinkHero(link)
                wirelessDriverRow(driver)
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading),
                                    GridItem(.flexible(), alignment: .topLeading)], spacing: 8) {
                    wirelessStatTile(bt, icon: "wave.3.right")
                    wirelessStatTile(awdl, icon: "antenna.radiowaves.left.and.right")
                    wirelessStatTile(airdrop, icon: "square.and.arrow.up")
                    wirelessStatTile(handoff, icon: "link")
                }
            }
        }
    }

    /// detail 首行作为格子摘要（引擎约定：首行是给人看的一句话，后面是展开明细）
    private func firstLine(_ s: String, fallback: String) -> String {
        guard !s.isEmpty else { return fallback }
        return s.split(separator: "\n").first.map(String.init) ?? fallback
    }

    /// 首行之后的剩余内容（作为格内展开明细）；只有一行就没有可展开的
    private func detailRemainder(_ s: String) -> String {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count > 1 else { return "" }
        return lines.dropFirst().joined(separator: "\n")
    }

    // MARK: 卡壳

    /// 三张卡共用：Card 外壳 + GPU 归属徽标 + 标题行右侧聚合态胶囊
    @ViewBuilder
    private func cardShell<Content: View>(_ id: String,
                                          @ViewBuilder content: (CheckCard) -> Content) -> some View {
        if let card = engine.cards.first(where: { $0.id == id }) {
            Card(title: card.title, icon: cardSymbol(id).0, tint: cardSymbol(id).1, contentPadding: 12, badge: { gpuBadge(card) }, trailing: {
                // 2026-12-11 用户定：胶囊旁的副标题小字不要，只留聚合态胶囊
                aggregateCapsule(card)
            }) {
                content(card)
            }
        }
    }

    private func cardSymbol(_ id: String) -> (String, Color) {
        switch id {
        case "nativevt": return ("display", Theme.blue)
        case "nvdec": return ("play.rectangle.fill", Theme.green)
        case "cuda": return ("cpu", Theme.cyan)
        case "wireless": return ("wifi", Theme.cyan)
        default: return ("shippingbox.fill", SkyCCMTheme.accent)
        }
    }

    /// GPU 归属徽标：标明这张卡测的是核显还是 N 卡（贴在标题右侧）。
    /// 无线卡特殊：徽标直接展示引擎解析出的网卡型号（系统 PCI ID 查表所得），不分类。
    @ViewBuilder
    private func gpuBadge(_ card: CheckCard) -> some View {
        let d = card.deviceInfo ?? ""
        if card.id == "wireless" {
            if !d.isEmpty { Chip(text: d, color: Theme.cyan) }
        } else {
            let isIntel = card.id == "nativevt" || d.contains("Intel") || d.contains("UHD")
            let isNV = d.contains("NVIDIA") || d.contains("NVK") || d.contains("NVMTL")
            if isIntel || isNV {
                let (text, tint) = isIntel ? ("Intel 核显", Theme.blue) : ("NVIDIA 独显", Theme.green)
                Chip(text: text, color: tint)
            }
        }
    }

    private func aggregateCapsule(_ card: CheckCard) -> some View {
        let s = card.aggregate
        let text: String
        let color: Color
        if engine.running && card.items.contains(where: { $0.state == .pending || $0.state == .running }) {
            // 还有未跑完的项：显示检测中
            text = "检测中"
            color = Theme.blue
        } else {
            switch s {
            case .pass: text = "通过"; color = Theme.green
            case .fail: text = "\(card.items.filter { $0.state == .fail }.count) 项失败"; color = Theme.red
            case .notEnabled: text = "有未启用"; color = Theme.amber
            default: text = "—"; color = Theme.dim2
            }
        }
        return Chip(text: text, color: color)
    }

    // MARK: 底栏

    private var footer: some View {
        let (p, all) = scored()
        return VStack(alignment: .leading, spacing: 3) {
            Text("本轮统计：\(all == 0 ? "—" : "\(p)/\(all) 项计分通过") · 全部检测用户域零提权（无 sudo / 无内核操作）")
            Text("v1：能力 / 会话级检测；实解往返与深测在 v2")
        }
        .font(.system(size: 10))
        .foregroundStyle(Theme.dim2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 报告导出

    private func exportReport() {
        let panel = NSSavePanel()
        panel.title = "导出体检报告"
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "SkyCC-体检报告-\(HealthChecks.fmt.string(from: engine.lastRun ?? Date()).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "-")).txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = HealthChecks.reportText(cards: engine.cards, ranAt: engine.lastRun)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            ToastCenter.shared.show("已导出体检报告 · \(url.lastPathComponent)")
        } catch {
            ToastCenter.shared.show("失败：报告写不出去 · \(error.localizedDescription)")
        }
    }
}
