import SwiftUI
import AppKit
import CoreImage

// SkyCC 轻量调色预览壳：只复刻侧栏/卡片/背景结构，单独编译约几秒。
// 参数存 UserDefaults（bundle id com.skycc.preview），也可用界面滑杆实时调。

enum PVTheme {
    static let bgHex: UInt32 = 0x1e1f21
    static let text = Color(red: 0.91, green: 0.92, blue: 0.94)
    static let dim = Color(red: 0.65, green: 0.68, blue: 0.73)
    static let dim2 = Color(red: 0.48, green: 0.51, blue: 0.56)
    static let accent = Color(red: 0.36, green: 0.61, blue: 0.94)
    static let bg = Color(red: 0.118, green: 0.122, blue: 0.129)
}

enum PVBlur {
    private static let ctx = CIContext(options: [.useSoftwareRenderer: false])
    private static var cache: [ObjectIdentifier: NSImage] = [:]
    static func low(_ img: NSImage, radius: CGFloat = 4) -> NSImage {
        let key = ObjectIdentifier(img)
        if let hit = cache[key] { return hit }
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return img }
        let ci = CIImage(cgImage: cg)
        let scale = img.size.width > 0 ? ci.extent.width / img.size.width : 1
        guard let f = CIFilter(name: "CIGaussianBlur") else { return img }
        f.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        f.setValue(radius * max(scale, 1), forKey: kCIInputRadiusKey)
        guard let out = f.outputImage?.cropped(to: ci.extent),
              let outCG = ctx.createCGImage(out, from: ci.extent) else { return img }
        let res = NSImage(cgImage: outCG, size: img.size)
        cache[key] = res
        return res
    }
}

// 原版侧栏壳清理：保留 macOS 26 NavigationSplitView 圆角布局，但杀掉玻璃背板层
struct PVSidebarClearer: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ nsView: Probe, context: Context) { nsView.scheduleApply() }
    final class Probe: NSView {
        private var work: DispatchWorkItem?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); scheduleApply() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); scheduleApply() }
        func scheduleApply() {
            work?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.applyNow() }
            work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: w)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.applyNow() }
        }
        private func applyNow() {
            guard let root = window?.contentView else { return }
            let modes = Set((ProcessInfo.processInfo.environment["PV_KILL"] ?? "backdrop").split(separator: "+").map(String.init))
            let doDump = ProcessInfo.processInfo.environment["PV_DUMP"] == "1"
            func killBackdrop(_ l: CALayer) {
                let n = String(describing: type(of: l))
                if (n == "CABackdropLayer" && modes.contains("backdrop")) ||
                   (n == "SDFPortalLayer" && modes.contains("portal")) ||
                   (n == "CASDFLayer" && modes.contains("casdf")) { l.opacity = 0 }
                if modes.contains("white"), let c = l.backgroundColor, let comps = c.components, comps.count >= 3 {
                    let r = comps[0], g = comps[1], b = comps[2]
                    let a = comps.count > 3 ? comps[3] : 1
                    if r > 0.95 && g > 0.95 && b > 0.95 && a > 0.9 && n == "CALayer" { l.opacity = 0 }
                }
                for s in l.sublayers ?? [] { killBackdrop(s) }
            }
            var dump = "\n--- apply \(Date()) ---\n"
            func walk(_ v: NSView) {
                let n = String(describing: type(of: v))
                if n == "NSBlurryAlleywayView" { v.isHidden = true }
                if n.contains("GlassEffectView") || n.contains("ConcentricGlass") {
                    if #available(macOS 26.0, *), let g = v as? NSGlassEffectView { g.style = .clear; g.tintColor = .clear }
                    else if modes.contains("kvc") {
                        if v.responds(to: Selector(("setStyle:"))) { v.setValue(0, forKey: "style") }
                        if v.responds(to: Selector(("setTintColor:"))) { v.setValue(NSColor.clear, forKey: "tintColor") }
                    }
                    if let l = v.layer { killBackdrop(l) }
                }
                if doDump, n.contains("Glass") || n.contains("Split") || n.contains("Sidebar") {
                    dump += "VIEW \(n) frame=\(v.frame) hidden=\(v.isHidden)\n"
                    if let l = v.layer {
                        func dl(_ x: CALayer, _ d: Int) {
                            dump += String(repeating: " ", count: d) + "\(String(describing: type(of: x))) op=\(x.opacity) frame=\(x.frame) bg=\(String(describing: x.backgroundColor))\n"
                            for y in x.sublayers ?? [] { dl(y, d + 1) }
                        }
                        dl(l, 2)
                    }
                }
                for s in v.subviews { walk(s) }
            }
            walk(root)
            if doDump { try? dump.write(toFile: "/tmp/pv_dump.txt", atomically: true, encoding: .utf8) }
        }
    }
}

final class PreviewModel: ObservableObject {
    @Published var cardBase: Double { didSet { save() } }
    @Published var cardGlow: Double { didSet { save() } }
    @Published var sideBase: Double { didSet { save() } }
    @Published var sideGlow: Double { didSet { save() } }
    @Published var pageMask: Double { didSet { save() } }
    @Published var solidHex: String { didSet { save() } }
    var solidBG: Color { Color(hex: UInt32(solidHex, radix: 16) ?? 0x1e1f21) }
    @Published var dark: Bool { didSet { save() } }
    @Published var showControls: Bool { didSet { save() } }
    @Published var pageImage: NSImage? { didSet { save() } }
    @Published var sidebarImage: NSImage? { didSet { save() } }
    @Published var pageImagePath: String { didSet { save() } }
    @Published var sidebarImagePath: String { didSet { save() } }

    init() {
        let d = UserDefaults.standard
        func dv(_ k: String, _ def: Double) -> Double { d.object(forKey: k) == nil ? def : d.double(forKey: k) }
        cardBase = dv("pv.cardBase", 0.20)
        cardGlow = dv("pv.cardGlow", 0.08)
        sideBase = dv("pv.cardBase", 0.20)
        sideGlow = dv("pv.cardGlow", 0.08)
        pageMask = dv("pv.pageMask", 0.72)
        solidHex = ProcessInfo.processInfo.environment["PV_BG"] ?? d.string(forKey: "pv.solidHex") ?? "1e1f21"
        dark = d.object(forKey: "pv.dark") == nil ? true : d.bool(forKey: "pv.dark")
        showControls = d.object(forKey: "pv.showControls") == nil ? true : d.bool(forKey: "pv.showControls")
        let pp = d.string(forKey: "pv.pagePath") ?? ""
        let sp = d.string(forKey: "pv.sidePath") ?? ""
        pageImagePath = pp ?? ""
        sidebarImagePath = sp ?? ""
        pageImage = pp.isEmpty ? nil : NSImage(contentsOfFile: pp)
        sidebarImage = sp.isEmpty ? nil : NSImage(contentsOfFile: sp)
    }

    static func findSkyCCFile(_ prefix: String) -> String? {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SkyCC")
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
        return items.first { $0.lastPathComponent.hasPrefix(prefix) }?.path
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(cardBase, forKey: "pv.cardBase")
        d.set(cardGlow, forKey: "pv.cardGlow")
        d.set(sideBase, forKey: "pv.sideBase")
        d.set(sideGlow, forKey: "pv.sideGlow")
        d.set(pageMask, forKey: "pv.pageMask")
        d.set(solidHex, forKey: "pv.solidHex")
        d.set(dark, forKey: "pv.dark")
        d.set(showControls, forKey: "pv.showControls")
        d.set(pageImagePath, forKey: "pv.pagePath")
        d.set(sidebarImagePath, forKey: "pv.sidePath")
    }

    func pickImage(sidebar: Bool) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        if p.runModal() == .OK, let url = p.url {
            if let img = NSImage(contentsOf: url) {
                if sidebar { sidebarImage = img; sidebarImagePath = url.path }
                else { pageImage = img; pageImagePath = url.path }
            }
        }
    }
}

struct PVClearSidebarBG: ViewModifier {
    let model: PreviewModel
    func body(content: Content) -> some View {
        let dark = model.dark
        content.background {
            ZStack {
                if let img = model.sidebarImage {
                    GeometryReader { geo in
                        Image(nsImage: PVBlur.low(img, radius: 4))
                            .resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                    }
                    (dark ? Color.black : Color.white).opacity(model.pageMask)
                }
                (dark ? Color.black : Color.white).opacity(model.cardBase)
                (dark ? Color.black : Color.white).opacity(model.cardGlow)
            }
        }
    }
}

struct PVCardBG: ViewModifier {
    let model: PreviewModel
    let radius: CGFloat
    func body(content: Content) -> some View {
        let dark = model.dark
        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(dark ? Color.black.opacity(model.cardBase) : Color.white.opacity(model.cardBase))
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill((dark ? Color.black : Color.white).opacity(model.cardGlow))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.white.opacity(dark ? 0.20 : 0.68), lineWidth: 0.8))
    }
}

struct PVHealthPage: View {
    @ObservedObject var model: PreviewModel
    private let green = Color(red: 0.33, green: 0.78, blue: 0.44)
    private let red = Color(red: 0.94, green: 0.40, blue: 0.38)
    private let amber = Color(red: 0.95, green: 0.72, blue: 0.32)
    private let cyan = Color(red: 0.32, green: 0.78, blue: 0.88)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            summaryCard
            HStack(alignment: .top, spacing: 14) {
                checkCard(title: "NativeVT", icon: "display", tint: Color(red:0.36,green:0.61,blue:0.94),
                          badge: "Intel 核显", badgeTint: Color(red:0.36,green:0.61,blue:0.94),
                          device: "Intel UHD Graphics 630 · 设备 ID 3E9B · 无独显依赖",
                          rows: [("Metal / VideoToolbox 可用", "通过", "0.2s"),
                                 ("H.264 硬解会话", "通过", "0.4s"),
                                 ("HEVC 硬解会话", "通过", "0.3s"),
                                 ("AV1 硬解支持", "不适用", "0.1s"),
                                 ("VideoProc 解码链路", "通过", "0.2s")])
                checkCard(title: "NVDEC", icon: "play.rectangle.fill", tint: green,
                          badge: "NVIDIA 独显", badgeTint: green,
                          device: "NVIDIA GeForce RTX 2070 Super Max-Q · 8 GB",
                          rows: [("VideoDecoder 会话", "通过", "0.5s"),
                                 ("H.264 解码往返", "通过", "0.7s"),
                                 ("HEVC 10bit 解码", "通过", "0.6s"),
                                 ("AV1 解码支持", "不适用", "0.1s"),
                                 ("NVDEC 并发会话", "通过", "0.4s")])
            }
            cudaCard
            wirelessCard
            driverCard
            footer
            Color.clear.frame(height: model.showControls ? 170 : 8)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "stethoscope")
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(PVTheme.accent))
            VStack(alignment: .leading, spacing: 2) {
                Text("体检中心").font(.system(size: 24, weight: .bold)).foregroundStyle(PVTheme.text)
                Text("NativeVT / NVDEC / CUDA / 无线生态 / 驱动组件 · 全程用户域零提权")
                    .font(.system(size: 10.5)).foregroundStyle(PVTheme.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 7) {
                Button("导出报告") {}
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.bordered).controlSize(.small)
                Button("开始体检") {}
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.10), lineWidth: 6)
                Circle().trim(from: 0, to: 1.0).stroke(green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(green)
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 6) {
                Text("全部通过（28 项计分检测）")
                    .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(green)
                HStack(spacing: 6) {
                    statPill("28 通过", green)
                    statPill("2 未启用", amber)
                    statPill("1 不适用", PVTheme.dim2)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text("上次体检 · 今天 09:12").font(.system(size: 10.5)).foregroundStyle(PVTheme.dim2)
                Text("通过 / 失败 计入健康度").font(.system(size: 10)).foregroundStyle(PVTheme.dim2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private func statPill(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
            .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.8))
    }

    private func cardHeader(_ title: String, icon: String, tint: Color, badge: String, badgeTint: Color, state: String, stateTint: Color) -> some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.20))
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            }.frame(width: 28, height: 28)
            Text(title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(PVTheme.text)
            statPill(badge, badgeTint)
            Spacer(minLength: 4)
            statPill(state, stateTint)
        }
    }

    private func inner<R: View>(@ViewBuilder _ content: () -> R) -> some View {
        content()
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(model.dark ? 0.05 : 0.032)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(model.dark ? 0.08 : 0.07), lineWidth: 0.8))
    }

    private func deviceBar(_ text: String, tint: Color) -> some View {
        inner {
            HStack(spacing: 7) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(PVTheme.dim).lineLimit(2)
                Spacer(minLength: 0)
            }
        }
    }

    private func checkRow(_ name: String, _ state: String, _ elapsed: String, last: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                stateIcon(state)
                Text(name).font(.system(size: 12)).foregroundStyle(state == "失败" ? PVTheme.text : PVTheme.dim)
                if state == "不适用" || state == "未启用" {
                    Text(state).font(.system(size: 10)).foregroundStyle(PVTheme.dim2)
                }
                Spacer(minLength: 4)
                Text(elapsed).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(PVTheme.dim2)
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(PVTheme.dim2)
            }
            .padding(.vertical, 7)
            if !last { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
        }
    }

    private func stateIcon(_ state: String) -> some View {
        Group {
            switch state {
            case "通过": Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(green)
            case "失败": Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(red)
            case "未启用": Image(systemName: "circle.fill").font(.system(size: 11)).foregroundStyle(amber)
            default: Image(systemName: "minus.circle").font(.system(size: 12)).foregroundStyle(PVTheme.dim2)
            }
        }
    }

    private func checkCard(title: String, icon: String, tint: Color, badge: String, badgeTint: Color, device: String, rows: [(String,String,String)]) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            cardHeader(title, icon: icon, tint: tint, badge: badge, badgeTint: badgeTint, state: "通过", stateTint: green)
            VStack(alignment: .leading, spacing: 8) {
                deviceBar(device, tint: tint)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                        checkRow(r.0, r.1, r.2, last: i == rows.count - 1)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private func metricTile(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(green)
                Text(label).font(.system(size: 10)).foregroundStyle(PVTheme.dim2)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(PVTheme.dim2)
            }
            Text(value).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(PVTheme.text).lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(model.dark ? 0.05 : 0.032)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(model.dark ? 0.08 : 0.07), lineWidth: 0.8))
    }

    private var cudaCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            cardHeader("CUDA", icon: "cpu", tint: cyan, badge: "NVIDIA 独显", badgeTint: green, state: "通过", stateTint: green)
            deviceBar("NVIDIA GeForce RTX 2070 Super Max-Q · CUDA 12.8", tint: cyan)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .topLeading), GridItem(.flexible(), spacing: 8, alignment: .topLeading),
                                GridItem(.flexible(), spacing: 8, alignment: .topLeading), GridItem(.flexible(), spacing: 8, alignment: .topLeading)], spacing: 8) {
                metricTile(label: "环境", value: "94/94", tint: cyan)
                metricTile(label: "算力", value: "CC 7.5", tint: cyan)
                metricTile(label: "库冒烟", value: "12/12", tint: cyan)
                metricTile(label: "NVRM", value: "570.86.16", tint: cyan)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private struct WFMetric { let caption: String; let value: String; let tint: Color? }

    private func wfColor(_ state: String) -> Color {
        switch state {
        case "通过": return green
        case "失败": return red
        case "未启用": return amber
        case "信息": return cyan
        default: return PVTheme.dim2
        }
    }

    private func parseWFLink(_ line: String) -> [WFMetric] {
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
                } else { channel = v }
            case "Transmit Rate":
                parsed = true; rate = v
                if Double(v) != nil { rate += " Mbps" }
            default: break
            }
        }
        if !parsed { status = line }
        return [
            WFMetric(caption: "状态", value: status, tint: status == "已连接" ? green : PVTheme.dim),
            WFMetric(caption: "PHY 模式", value: phy, tint: nil),
            WFMetric(caption: "信道", value: channel, tint: nil),
            WFMetric(caption: "频段", value: band, tint: nil),
            WFMetric(caption: "速率", value: rate, tint: nil),
        ]
    }

    private func wfMetricCell(_ m: WFMetric) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(m.caption).font(.system(size: 9.5, weight: .medium)).foregroundStyle(PVTheme.dim2).lineLimit(1)
            Text(m.value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(m.tint ?? PVTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wirelessLinkHero() -> some View {
        let metrics = parseWFLink("Status: Connected · PHY Mode: 802.11ac · Channel: 153 (5GHz, 80MHz) · Transmit Rate: 260")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(cyan.opacity(0.16))
                    Image(systemName: "wifi").font(.system(size: 11, weight: .semibold)).foregroundStyle(cyan)
                }.frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Wi-Fi 链路").font(.system(size: 12, weight: .semibold)).foregroundStyle(PVTheme.text)
                    Text("实时链路摘要").font(.system(size: 9.5)).foregroundStyle(PVTheme.dim2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(PVTheme.dim2)
            }
            HStack(alignment: .center, spacing: 0) {
                ForEach(Array(metrics.enumerated()), id: \.offset) { i, m in
                    if i > 0 {
                        Rectangle().fill(Color.primary.opacity(0.09)).frame(width: 1, height: 27).padding(.horizontal, 9)
                    }
                    wfMetricCell(m)
                }
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(model.dark ? 0.05 : 0.032)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(model.dark ? 0.08 : 0.07), lineWidth: 0.8))
    }

    private func wirelessDriverRow() -> some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(green.opacity(0.16))
                Image(systemName: "wifi").font(.system(size: 11, weight: .semibold)).foregroundStyle(green)
            }.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text("Wi-Fi 驱动在位").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(PVTheme.dim2)
                Text("AirportItlwm 2.5.19 已加载").font(.system(size: 12, weight: .semibold)).foregroundStyle(PVTheme.text).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(PVTheme.dim2)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(model.dark ? 0.05 : 0.032)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(model.dark ? 0.08 : 0.07), lineWidth: 0.8))
    }

    private func wirelessTile(icon: String, label: String, value: String, state: String) -> some View {
        let tint = wfColor(state)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.14))
                    Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                }.frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(label).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(PVTheme.dim2).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(PVTheme.dim2)
                    }
                    Text(value)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PVTheme.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(model.dark ? 0.05 : 0.032)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(model.dark ? 0.08 : 0.07), lineWidth: 0.8))
    }

    private var wirelessCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            cardHeader("无线生态", icon: "wifi", tint: cyan, badge: "Intel Wi-Fi 6 AX200", badgeTint: cyan, state: "通过", stateTint: green)
            deviceBar("Intel Wi-Fi 6 AX200 · PCI 8086:2723 · 网络与蓝牙", tint: cyan)
            wirelessLinkHero()
            wirelessDriverRow()
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .topLeading), GridItem(.flexible(), spacing: 8, alignment: .topLeading)], spacing: 8) {
                wirelessTile(icon: "wave.3.right", label: "蓝牙固件加载", value: "IntelBluetoothFirmware 已加载 · 蓝牙 On · v8641 c8641", state: "通过")
                wirelessTile(icon: "antenna.radiowaves.left.and.right", label: "AWDL 接口", value: "awdl0 接口在位（Apple 无线直连链路）", state: "通过")
                wirelessTile(icon: "square.and.arrow.up", label: "隔空投送", value: "AirDrop: Supported · awdl0 up", state: "通过")
                wirelessTile(icon: "link", label: "接力/连续互通前提", value: "AWDL + 蓝牙 On + sharingd 三前提齐备", state: "通过")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private var driverCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            cardHeader("驱动组件", icon: "shippingbox.fill", tint: PVTheme.accent, badge: "实时状态", badgeTint: PVTheme.dim2, state: "全部就绪", stateTint: green)
            VStack(alignment: .leading, spacing: 5) {
                Text("NVIDIA").font(.system(size: 10, weight: .semibold)).foregroundStyle(PVTheme.dim2)
                compRow("NVDANV50Hal", bundle: "com.apple.nvidia.driver", ver: "570.86.16")
                compRow("NVDAResman", bundle: "com.apple.nvidia.driver", ver: "570.86.16")
                compRow("GeForce", bundle: "com.apple.nvidia.driver", ver: "570.86.16")
                Divider().opacity(0.2)
                Text("网卡").font(.system(size: 10, weight: .semibold)).foregroundStyle(PVTheme.dim2).padding(.top, 4)
                compRow("AirportItlwm", bundle: "com.skycc.AirportItlwm", ver: "2.5.20")
                compRow("BlueToolFixup", bundle: "com.skycc.BlueToolFixup", ver: "2.7.4")
                compRow("IntelBluetoothFirmware", bundle: "com.skycc.IntelBluetoothFirmware", ver: "2.5.0")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private func compRow(_ name: String, bundle: String, ver: String) -> some View {
        HStack(spacing: 9) {
            Circle().fill(green).frame(width: 7, height: 7)
            Text(name).font(.system(size: 11.5, weight: .medium, design: .monospaced)).foregroundStyle(PVTheme.text).lineLimit(1)
            Text(bundle).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(PVTheme.dim2).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            Text(ver).font(.system(size: 10.5, weight: .medium, design: .monospaced)).foregroundStyle(PVTheme.dim)
            statPill("已加载", green)
        }
        .padding(.vertical, 4)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("本轮统计：28/31 项计分通过 · 全部检测用户域零提权（无 sudo / 无内核操作）")
            Text("v1：能力 / 会话级检测；实解往返与深测在 v2")
        }
        .font(.system(size: 10)).foregroundStyle(PVTheme.dim2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PVStatusPage: View {
    @ObservedObject var model: PreviewModel
    private let blue = Color(red: 0.36, green: 0.61, blue: 0.94)
    private let cyan = Color(red: 0.32, green: 0.78, blue: 0.88)
    private let green = Color(red: 0.33, green: 0.78, blue: 0.44)
    private let purple = Color(red: 0.62, green: 0.48, blue: 0.96)
    private let amber = Color(red: 0.95, green: 0.72, blue: 0.32)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            previewHero
            groupCard(title: "CPU 监控", icon: "cpu", tint: blue, items: [
                ("thermometer.medium", "温度", "SMC · TC0P"),
                ("gauge", "频率", "MSR · IA32_PERF_STATUS"),
                ("cpu", "占用率", "内核 mach 采样"),
                ("bolt.fill", "功耗", "SMC · PCPT"),
                ("fanblades.fill", "风扇转速", "EC · 0x0464"),
                ("cpu", "核显占用率", "IOAccelerator"),
                ("memorychip", "核显显存占用", "IOAccelerator"),
            ])
            groupCard(title: "GPU 监控", icon: "bolt.horizontal.fill", tint: purple, items: [
                ("thermometer.medium", "温度", "NVAccel"),
                ("gauge", "频率", "NVAccel · core_mhz"),
                ("bolt.horizontal.fill", "占用率", "NVAccel · 5s 均值"),
                ("bolt.fill", "功耗", "NVAccel · power_avg"),
                ("fanblades.fill", "风扇转速", "EC · 0x046C"),
                ("bolt.horizontal.fill", "GR 占用率", "NVAccel · 瞬时"),
                ("memorychip", "显存占用", "NVAccel"),
            ])
            EqualHeightPVHStack(spacing: 14) {
                memDiskCard
                netCard
            }
            footer
            Color.clear.frame(height: model.showControls ? 170 : 8)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "menubar.dock.rectangle")
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(blue))
            VStack(alignment: .leading, spacing: 2) {
                Text("状态栏").font(.system(size: 24, weight: .bold)).foregroundStyle(PVTheme.text)
                Text("监控项逐项开关 · 按盘显示").font(.system(size: 10.5)).foregroundStyle(PVTheme.dim)
            }
            Spacer(minLength: 8)
            pill("已启用 3 项", green)
        }
    }

    private func pill(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.14)))
        .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.8))
    }

    private var previewHero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(blue.opacity(0.20))
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                    Image(systemName: "menubar.rectangle").font(.system(size: 13, weight: .semibold)).foregroundStyle(blue)
                }.frame(width: 28, height: 28)
                Text("菜单栏预览").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(PVTheme.text)
                Text("实时所见即所得").font(.system(size: 10)).foregroundStyle(PVTheme.dim2)
                Spacer(minLength: 4)
                pill("实时同步", green)
            }
            HStack(spacing: 8) {
                Circle().fill(green).frame(width: 7, height: 7)
                previewSegment("CPU", "62°C")
                previewSegment("RAM", "42%")
                previewSegment("↑", "1.2 MB/s")
                previewSegment("↓", "4.8 MB/s")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(model.dark ? 0.28 : 0.06)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
            Text("实际渲染在菜单栏上，跟随系统深浅色；窗口窄时预览自动换行，菜单栏里仍单行拼接。")
                .font(.system(size: 10.5)).foregroundStyle(PVTheme.dim2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private func previewSegment(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 8.5, weight: .medium)).foregroundStyle(PVTheme.dim2)
            Text(value).font(.system(size: 11.5, weight: .medium).monospacedDigit()).foregroundStyle(PVTheme.text)
        }
    }

    private func groupCard(title: String, icon: String, tint: Color, items: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.20))
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                    Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
                }.frame(width: 28, height: 28)
                Text(title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(PVTheme.text)
                Spacer(minLength: 4)
                pill("\(items.count) 项", PVTheme.dim)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    toggleTile(icon: item.0, title: item.1, note: item.2, defaultOn: i == 0)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private func toggleTile(icon: String, title: String, note: String, defaultOn: Bool) -> some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(defaultOn ? blue.opacity(0.20) : Color.primary.opacity(0.06))
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(defaultOn ? blue : PVTheme.dim)
            }.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PVTheme.text).lineLimit(1)
                Text(note).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(PVTheme.dim2).lineLimit(1)
            }
            Spacer(minLength: 4)
            ZStack(alignment: defaultOn ? .trailing : .leading) {
                Capsule().fill(defaultOn ? AnyShapeStyle(blue) : AnyShapeStyle(Color.primary.opacity(0.22)))
                Capsule().strokeBorder(defaultOn ? Color.white.opacity(0.26) : Color.primary.opacity(0.16), lineWidth: 0.8)
                Circle().fill(Color.white).frame(width: 16, height: 16).padding(2)
            }.frame(width: 38, height: 20)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(model.dark ? 0.05 : 0.032)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(defaultOn ? blue.opacity(0.30) : Color.primary.opacity(model.dark ? 0.08 : 0.07), lineWidth: 0.8))
    }

    private var memDiskCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(cyan.opacity(0.20))
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                    Image(systemName: "memorychip").font(.system(size: 13, weight: .semibold)).foregroundStyle(cyan)
                }.frame(width: 28, height: 28)
                Text("内存与硬盘").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(PVTheme.text)
                Spacer(minLength: 4)
                pill("3 项", PVTheme.dim)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("内存").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(PVTheme.dim2)
                toggleTile(icon: "memorychip", title: "占用率", note: "内核 mach 采样", defaultOn: true)
                Text("硬盘").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(PVTheme.dim2).padding(.top, 3)
                toggleTile(icon: "internaldrive", title: "disk0 · NVMe SSD", note: "SMART · 温度", defaultOn: false)
                toggleTile(icon: "internaldrive", title: "disk1 · NVMe SSD", note: "SMART · 温度", defaultOn: false)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private var netCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(amber.opacity(0.20))
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(amber)
                }.frame(width: 28, height: 28)
                Text("网速").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(PVTheme.text)
                Spacer(minLength: 4)
                pill("3 项", PVTheme.dim)
            }
            VStack(alignment: .leading, spacing: 7) {
                toggleTile(icon: "arrow.down", title: "仅下行", note: "getifaddrs 差值", defaultOn: false)
                toggleTile(icon: "arrow.up", title: "仅上行", note: "getifaddrs 差值", defaultOn: false)
                toggleTile(icon: "arrow.up.arrow.down", title: "上下行", note: "getifaddrs 差值", defaultOn: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    private var footer: some View {
        Text("状态栏监控项改动即时生效 · 实际拼接顺序：CPU → iGPU → dGPU → 内存 → 硬盘 → 网速")
            .font(.system(size: 10)).foregroundStyle(PVTheme.dim2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EqualHeightPVHStack: Layout {
    var spacing: CGFloat = 14
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = subviews.map { $0.sizeThatFits(.unspecified) }
        let h = natural.map(\.height).max() ?? 0
        let w = proposal.width ?? (natural.map(\.width).reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0)))
        return CGSize(width: w, height: h)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let h = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        let cw = (bounds.width - spacing * CGFloat(max(subviews.count - 1, 0))) / CGFloat(max(subviews.count, 1))
        var x = bounds.minX
        for s in subviews {
            s.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: cw, height: h))
            x += cw + spacing
        }
    }
}

struct PreviewRoot: View {
    @ObservedObject var model: PreviewModel
    @State private var page: Int = {
        switch ProcessInfo.processInfo.environment["PV_PAGE"] {
        case "health": return 2
        case "status": return 3
        default: return 0
        }
    }()
    let items: [(String, String)] = [
        ("gauge", "设备概览"), ("waveform.path.ecg", "性能监测"), ("stethoscope", "体检中心"),
        ("menubar.dock.rectangle", "状态栏"), ("slider.horizontal.3", "设备控制"),
        ("keyboard", "灯光矩阵"), ("shippingbox.fill", "驱动组件"), ("gearshape.fill", "设置")
    ]

    var body: some View {
        ZStack {
            GeometryReader { geo in
                if let img = model.pageImage {
                    Image(nsImage: PVBlur.low(img, radius: 4)).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                    model.solidBG.opacity(model.pageMask)
                } else {
                    model.solidBG
                }
            }.ignoresSafeArea()
            NavigationSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "s.circle.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                    Text("SkyCC").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 14)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                            Button { page = i } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.0).frame(width: 22)
                                    Text(item.1).font(.system(size: 13, weight: page == i ? .semibold : .regular))
                                    Spacer()
                                }
                                .foregroundStyle(page == i ? Color.white : Color.white.opacity(0.82))
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 10).fill(page == i ? PVTheme.accent.opacity(0.28) : Color.clear))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 10)
                }
                HStack(spacing: 8) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("核心服务").font(.system(size: 10)).foregroundStyle(PVTheme.dim)
                        Text("运行正常").font(.system(size: 12, weight: .semibold)).foregroundStyle(PVTheme.text)
                    }
                    Spacer()
                    Image(systemName: "power").foregroundStyle(PVTheme.dim)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.18)))
                .padding(12)
            }
            .frame(minWidth: 232, idealWidth: 232, maxWidth: 232)
            .frame(maxHeight: .infinity)
            .modifier(PVClearSidebarBG(model: model))
            .sidebarClearPreview()
        } detail: {
            ZStack(alignment: .topLeading) {
                ScrollView {
                    if page == 2 {
                        PVHealthPage(model: model)
                    } else if page == 3 {
                        PVStatusPage(model: model)
                    } else {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 10) {
                            Image(systemName: "gauge").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 38, height: 38).background(RoundedRectangle(cornerRadius: 10).fill(PVTheme.accent))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("设备概览").font(.system(size: 24, weight: .bold)).foregroundStyle(PVTheme.text)
                                Text("设备 · 存储").font(.system(size: 11)).foregroundStyle(PVTheme.dim)
                            }
                            Spacer()
                            Text("预览壳 · 实时调透明度").font(.system(size: 11)).foregroundStyle(PVTheme.dim)
                        }.padding(.top, 18)
                        heroCard
                        HStack(alignment: .top, spacing: 14) {
                            deviceCard
                            systemCard
                        }
                        storageCard
                        Color.clear.frame(height: model.showControls ? 170 : 8)
                    }.padding(.horizontal, 22)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if model.showControls { controlPanel.padding(14) }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .preferredColorScheme(model.dark ? .dark : .light)
        .frame(minWidth: 1020, minHeight: ProcessInfo.processInfo.environment["PV_TALL"] == "1" ? 1060 : 732)
        }
    }

    var heroCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "laptopcomputer").font(.system(size: 28)).foregroundStyle(PVTheme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("Intel® NUC 9 Extreme Laptop Kit - LAPQC71D").font(.system(size: 15, weight: .bold)).foregroundStyle(PVTheme.text)
                Text("macOS Tahoe 26.7.3  ·  MacBookPro16,1").font(.system(size: 10)).foregroundStyle(PVTheme.dim)
            }
            Spacer()
            HStack(spacing: 18) {
                stat("运行时长", "5 小时 18 分"); stat("进程", "723"); stat("热压", "正常"); stat("电源", "常规")
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.black.opacity(0.12)))
        .modifier(PVCardBG(model: model, radius: 22))
    }

    func stat(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(t).font(.system(size: 9)).foregroundStyle(PVTheme.dim2)
            Text(v).font(.system(size: 11, weight: .semibold)).foregroundStyle(PVTheme.text)
        }
    }

    func row(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(PVTheme.accent)
                .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08)))
            Text(title).font(.system(size: 12)).foregroundStyle(PVTheme.dim)
            Spacer()
            Text(value).font(.system(size: 12, weight: .semibold)).foregroundStyle(PVTheme.text)
        }
    }

    var deviceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "desktopcomputer").foregroundStyle(PVTheme.accent)
                Text("设备").font(.system(size: 15, weight: .bold)).foregroundStyle(PVTheme.text)
            }
            Divider().opacity(0.25)
            row("cpu", "处理器", "Intel Core i7-9750H 2.60GHz")
            row("display", "图形", "UHD 630 + RTX 2070 Super Max-Q")
            row("memorychip", "内存", "16 GB 2667 MHz DDR4")
            row("internaldrive.fill", "启动卷", "/ (426.6 GB)")
            row("display", "显示器", "内建显示器 (15.6\")")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    var systemCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape").foregroundStyle(PVTheme.accent)
                Text("系统").font(.system(size: 15, weight: .bold)).foregroundStyle(PVTheme.text)
            }
            Divider().opacity(0.25)
            row("apple.logo", "系统版本", "macOS Tahoe 26.7.3")
            row("hammer", "构建版本", "25G342")
            row("number", "序列号", "C02F5DYMD6N")
            row("clock", "启动时间", "5 小时 18 分")
            row("checkmark.circle.fill", "系统状态", "正常")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    var storageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "internaldrive.fill").foregroundStyle(PVTheme.accent)
                Text("存储").font(.system(size: 15, weight: .bold)).foregroundStyle(PVTheme.text)
                Spacer()
                Text("5 个卷").font(.system(size: 10)).foregroundStyle(PVTheme.dim)
            }
            Divider().opacity(0.25)
            ForEach([("/Volumes/Data", 45.0), ("/", 61.0), ("/Volumes/System", 48.0)], id: \.0) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(item.0).font(.system(size: 12, weight: .medium)).foregroundStyle(PVTheme.text)
                        Spacer()
                        Text("\(Int(item.1))%").font(.system(size: 11, weight: .semibold)).foregroundStyle(PVTheme.text)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.12))
                            Capsule().fill(PVTheme.accent).frame(width: g.size.width * item.1 / 100)
                        }
                    }.frame(height: 3)
                }
            }
        }
        .padding(16)
        .modifier(PVCardBG(model: model, radius: 22))
    }

    var controlPanel: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Toggle("深色", isOn: $model.dark).toggleStyle(.switch).controlSize(.mini)
                Toggle("显示控制", isOn: $model.showControls).toggleStyle(.switch).controlSize(.mini)
                Button("页面背景图") { model.pickImage(sidebar: false) }
                Button("侧栏背景图") { model.pickImage(sidebar: true) }
                Button("清除背景图") { model.pageImage = nil; model.pageImagePath = ""; model.sidebarImage = nil; model.sidebarImagePath = "" }
            }
            .font(.system(size: 10))
            HStack(spacing: 6) {
                Text("纯色底").font(.system(size: 10)).foregroundStyle(PVTheme.dim)
                ForEach([("灰","808080"),("红","c0392b"),("绿","2e8b57"),("蓝","2e5aac"),("亮","d8dde3"),("黑","1e1f21")], id: \.0) { item in
                    Button(item.0) { model.solidHex = item.1 }
                        .font(.system(size: 10))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            }
            sliderRow("统一底色", $model.cardBase)
            sliderRow("统一柔光", $model.cardGlow)
            sliderRow("背景蒙色", $model.pageMask)
            HStack {
                Text(String(format: "统一 %.2f / 柔光 %.2f / 蒙色 %.2f（卡片与侧栏同一参数）",
                            model.cardBase, model.cardGlow, model.pageMask))
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(PVTheme.text)
                Spacer()
                Button("复制参数") {
                    let s = String(format: "base=%.2f glow=%.2f pageMask=%.2f",
                                   model.cardBase, model.cardGlow, model.pageMask)
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
                }.font(.system(size: 10))
            }
        }
        .padding(12)
        .frame(maxWidth: 720)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(model.dark ? 0.72 : 0.10)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.2), lineWidth: 0.7))
    }

    func sliderRow(_ title: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 10)).foregroundStyle(PVTheme.dim).frame(width: 54, alignment: .leading)
            Slider(value: value, in: 0...1).controlSize(.mini)
            Text(String(format: "%.2f", value.wrappedValue)).font(.system(size: 10).monospacedDigit()).foregroundStyle(PVTheme.text).frame(width: 30, alignment: .trailing)
        }
    }
}

extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255) }
}

extension View {
    @ViewBuilder func sidebarClearPreview() -> some View {
        self.background(PVSidebarClearer().allowsHitTesting(false))
    }
}

@main
struct SkyCCPreviewApp: App {
    @StateObject private var model = PreviewModel()
    var body: some Scene {
        WindowGroup("SkyCC Preview") {
            PreviewRoot(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1020, height: 732)
    }
}
