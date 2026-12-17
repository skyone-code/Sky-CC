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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                overviewRow
                // 设计稿定稿：核显（NativeVT）与独显（NVDEC）并列，CUDA 单独一列全宽
                HStack(alignment: .top, spacing: 14) {
                    vtCard.frame(maxWidth: .infinity, alignment: .topLeading)
                    nvdecCard.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                cudaCard
                wirelessCard
                driverComponentsCard
                footer
            }
            .padding(22)
        }
        .pageToolbarHeader(title: "体检中心", sub: "NativeVT / NVDEC / CUDA / 无线生态 / 驱动组件 · 全程用户域零提权", icon: "stethoscope") {
            headerButtons
        }
        .onAppear {
            refreshDriverComponents()
            // 首次打开（无缓存）自动跑一轮；有缓存先展示缓存，等手动重新体检
            if engine.lastRun == nil { engine.startRun() }
        }
    }

    // MARK: 驱动组件卡（原 NVIDIA/网卡驱动页的状态卡移入；实时状态展示，不参与体检计分）

    private func refreshDriverComponents() {
        nvidiaComps = NvidiaUpdate.components()
        for spec in NetworkUpdate.specs {
            networkComps[spec.id] = NetworkUpdate.component(spec)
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
        Card(title: "驱动组件", trailing: {
            Text("NVIDIA + 网卡 · 实时状态（不计分）")
                .font(.system(size: 10)).foregroundStyle(Theme.dim2)
        }) {
            VStack(alignment: .leading, spacing: 0) {
                // —— NVIDIA 组：只列驱动组件条目（2026-11-23 用户定：设备/遥测行去掉，
                //    显卡身份已在各体检卡与驱动页显示，不在这里重复）——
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

                // —— 网卡组：四个 kext（AirportItlwm / BlueToolFixup / IntelBT*）——
                Text("网卡")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.dim2)
                    .padding(.top, 10).padding(.bottom, 2)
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
                expanded = []
                engine.startRun()
            } label: {
                HStack(spacing: 6) {
                    if engine.running {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "stethoscope")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(engine.running ? "体检中…" : "开始体检")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(Theme.blue)
                .background(Theme.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.blue.opacity(0.35), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(engine.running)
            .help("跑一轮三线体检（VT 探测 + NVDEC 会话 + CUDA 四层）")

            Button {
                exportReport()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 10.5, weight: .medium))
                    Text("导出报告").font(.system(size: 12))
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(Theme.dim)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(engine.running || engine.cards.allSatisfy { $0.items.allSatisfy { $0.state == .pending } })
            .help("导出纯文本报告（含机器标识与逐项结果），方便贴群求助")
        }
    }

    // MARK: 总览行（进度环 + 四态统计）

    private var overviewRow: some View {
        HStack(spacing: 14) {
            ring
            VStack(alignment: .leading, spacing: 4) {
                Text(overallText)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(overallColor)
                Text(statLine)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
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
        .padding(14)
        .modifier(GlassCardSurface(shape: RoundedRectangle(cornerRadius: 12, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Theme.line, lineWidth: 1))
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

    private func stateText(_ s: CheckState) -> String? {
        switch s {
        case .notEnabled: return "未启用"
        case .notApplicable: return "不适用"
        default: return nil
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
                        .font(.system(size: 11.5))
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
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
            .padding(.vertical, 2)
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
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.dim)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(tint.opacity(0.25), lineWidth: 0.8))
    }

    // MARK: NativeVT 卡（全宽）

    private var vtCard: some View {
        cardShell("nativevt") { card in
            VStack(alignment: .leading, spacing: 7) {
                if let d = card.deviceInfo {
                    deviceBar(d, tint: Theme.blue)
                }
                ForEach(card.items) { item in
                    CheckRow(item: item, expanded: $expanded)
                }
            }
        }
    }

    // MARK: NVDEC 卡

    private var nvdecCard: some View {
        cardShell("nvdec") { card in
            VStack(alignment: .leading, spacing: 8) {
                if let d = card.deviceInfo {
                    deviceBar(d, tint: Theme.green)
                }
                // GPU 前提是引擎内部判定项（设备条已展示 GPU 身份），不在卡上显示
                ForEach(card.items.filter { $0.id != "nvdec.gpu" }) { item in
                    CheckRow(item: item, expanded: $expanded)
                }
            }
        }
    }

    // MARK: CUDA 卡（四宫格指标 + 行）

    private var cudaCard: some View {
        cardShell("cuda") { card in
            VStack(alignment: .leading, spacing: 8) {
                if let d = card.deviceInfo {
                    deviceBar(d, tint: Theme.cyan)
                }
                cudaTiles(card)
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
                .lineLimit(1)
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
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(isExpanded ? Theme.blue.opacity(0.4) : .clear, lineWidth: 0.8))
        .contentShape(Rectangle())
        .onTapGesture {
            guard hasDetail else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                if isExpanded { expanded.remove(id) } else { expanded.insert(id) }
            }
        }
    }

    // MARK: 无线生态卡（两列信息格，点格子展开明细）

    private var wirelessCard: some View {
        cardShell("wireless") { card in
            VStack(alignment: .leading, spacing: 8) {
                if let d = card.deviceInfo {
                    deviceBar(d, tint: Theme.cyan)
                }
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], spacing: 8) {
                    ForEach(card.items) { it in
                        tile(id: it.id, label: it.name,
                             value: firstLine(it.detail, fallback: "—"),
                             // 引擎约定：detail 首行是格子摘要，展开显首行之后的部分
                             detail: detailRemainder(it.detail), item: it)
                    }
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
            Card(title: card.title, badge: { gpuBadge(card) }, trailing: {
                // 2026-12-11 用户定：胶囊旁的副标题小字不要，只留聚合态胶囊
                aggregateCapsule(card)
            }) {
                content(card)
            }
        }
    }

    /// GPU 归属徽标：标明这张卡测的是核显还是 N 卡（贴在标题右侧）。
    /// 无线卡特殊：徽标直接展示引擎解析出的网卡型号（系统 PCI ID 查表所得），不分类。
    @ViewBuilder
    private func gpuBadge(_ card: CheckCard) -> some View {
        let d = card.deviceInfo ?? ""
        if card.id == "wireless" {
            if !d.isEmpty {
                Text(d)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.cyan)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.cyan.opacity(0.14), in: Capsule())
            }
        } else {
            let isIntel = card.id == "nativevt" || d.contains("Intel") || d.contains("UHD")
            let isNV = d.contains("NVIDIA") || d.contains("NVK") || d.contains("NVMTL")
            if isIntel || isNV {
                let (text, tint) = isIntel ? ("Intel 核显", Theme.blue) : ("NVIDIA 独显", Theme.green)
                Text(text)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(tint.opacity(0.14), in: Capsule())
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
        return Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }

    // MARK: 底栏

    private var footer: some View {
        HStack(spacing: 14) {
            let (p, all) = scored()
            Text("本轮统计：\(all == 0 ? "—" : "\(p)/\(all) 项计分通过")")
            Text("·")
            Text("全部检测用户域零提权（无 sudo / 无内核操作）")
            Text("·")
            Text("v1：能力 / 会话级检测；实解往返与深测在 v2")
            Spacer(minLength: 0)
        }
        .font(.system(size: 10))
        .foregroundStyle(Theme.dim2)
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
