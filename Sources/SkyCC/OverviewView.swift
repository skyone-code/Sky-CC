//
//  OverviewView.swift
//  Sky CC —— 概览页
//
//  3.0.4.5（2026-11-14 用户要求）重新拆页：
//   · 「性能」页只留 CPU / GPU / 内存 / 网络四张卡；
//   · 「控制」页的风扇转速卡、「性能」页的存储/电池两卡、「设置」页顶部的
//     设备 / 本机两张身份卡，全部集中到本页。
//   · 性能页顶部的机型 hero 条（MacBook Pro 16 英寸…）迁来本页最上方；
//     风扇 / 电池两卡并排双列；电池卡不再显示循环次数读不到的小字说明。
//
//  2026-12-14（用户要求）：风扇 / 电池两卡迁回「性能监测」页（MonitorView.swift），
//  实时转速租约随之搬走；本页现为 机型 hero + 身份卡 + 存储三段。
//
//  数据照旧来自 MonitorStore 的同一份快照，页面本身不发请求。
//

import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var backend: BackendService
    @EnvironmentObject var store: MonitorStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !backend.kextLoaded { KextBanner() }
                // 页头已挪进系统工具栏（pageToolbarHeader，2026-12-14 B 方案）
                // 机型 hero 条（2026-11-14 用户要求：放在页标题之下、身份卡之上）
                MonitorHeroBar()
                // 设备 / 本机两张身份卡（内部双列）；系统与启动参数已迁设置页底部
                SystemIdentitySection()
                // 2026-12-14（用户要求）：风扇 / 电池两卡迁去「性能监测」页，本页只剩存储
                diskCard
            }
            .padding(16)
        }
        .pageToolbarHeader(title: "设备概览", sub: "设备 · 存储", icon: "gauge") {
            LiveBadge(connected: store.connected,
                      updatedAt: store.updatedAt,
                      ms: store.snapshotMs)
        }

        .onAppear {
            // 2026-12-14：风扇卡已迁去「性能监测」页，实时转速租约随之搬走；
            // 本页存储卡的卷读写速率仍是实时量，保留 1 秒快速轮询
            store.demandFast(true, page: "overview")
        }
        .onDisappear {
            store.demandFast(false, page: "overview")
        }
    }

    // MARK: - 存储

    private var diskCard: some View {
        Card(title: "存储",
             trailing: { Chip(text: "\(store.disks.count) 个卷", color: Theme.green) }) {
            VStack(alignment: .leading, spacing: 0) {
                if store.disks.isEmpty {
                    Text("读取中…").font(.system(size: 12.5)).foregroundStyle(Theme.dim)
                } else {
                    ForEach(Array(store.disks.enumerated()), id: \.offset) { idx, d in
                        volumeRow(d)
                        if idx < store.disks.count - 1 {
                            SkyCardDivider()
                        }
                    }
                }
                SkyCardDivider().padding(.top, 10)
                smartSection
            }
        }
    }

    /// 逐盘 SMART 条目（后端 smartList()）；未覆盖的盘会带 covered=false
    private var smartList: [[String: Any]] {
        (BackendService.array(store.overview, "smart") as? [[String: Any]]) ?? []
    }

    private var smartSection: some View {
        let list = smartList
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("硬盘健康")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                Text("NVMe SMART · \(list.count) 块盘")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.dim2)
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
            .padding(.bottom, 2)

            if list.isEmpty {
                Text("读取中…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .padding(.vertical, 8)
            } else if list.count == 1 {
                smartBlock(list[0])
            } else if list.count == 2 {
                HStack(alignment: .top, spacing: 0) {
                    smartBlock(list[0])
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 1)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                    smartBlock(list[1])
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 16),
                    GridItem(.flexible(), spacing: 16)
                ], alignment: .leading, spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.offset) { _, e in
                        smartBlock(e)
                    }
                }
            }
        }
    }

    private func smartBlock(_ e: [String: Any]) -> some View {
        let ok = BackendService.bool(e, "ok") ?? false
        let covered = BackendService.bool(e, "covered") ?? false
        let bsd = BackendService.string(e, "bsd") ?? "—"
        let model = BackendService.string(e, "model") ?? ""
        let temp = BackendService.double(e, "temperature_c")
        let used = BackendService.int(e, "percentage_used") ?? 0
        let spare = BackendService.int(e, "available_spare") ?? 0
        let title = model.isEmpty ? bsd : "\(bsd) · \(model)"
        let readBytes = (BackendService.double(e, "data_units_read") ?? 0) * 512_000
        let writeBytes = (BackendService.double(e, "data_units_written") ?? 0) * 512_000
        let help: String = {
            if !ok {
                return BackendService.string(e, "error") ?? (covered ? "读取失败" : "未覆盖")
            }
            return "累计读取 \(Fmt.bytes(readBytes)) · 累计写入 \(Fmt.bytes(writeBytes))"
        }()
        return HStack(alignment: .center, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill((ok ? Theme.green : Theme.dim2).opacity(0.12))
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder((ok ? Theme.green : Theme.dim2).opacity(0.24), lineWidth: 0.7)
                Image(systemName: ok ? "checkmark" : "minus")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(ok ? Theme.green : Theme.dim2)
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if ok {
                    Text("正常 · 已用寿命 \(used)% · 可用备件 \(spare)%")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                } else {
                    Text(covered ? "读取失败" : "未覆盖")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.dim2)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if ok {
                Text("\(Fmt.celsius(temp))℃")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(store.tempColor(temp ?? 0))
            }
        }
        .padding(.vertical, 8)
        .help(help)
    }

    private func volumeRow(_ d: [String: Any]) -> some View {
        let pct = Double(BackendService.int(d, "percent") ?? 0)
        let mount = BackendService.string(d, "mount") ?? "—"
        let dev = BackendService.string(d, "device") ?? ""
        let fs = (BackendService.string(d, "fstype") ?? "").uppercased()
        let barColor: Color = pct > 85 ? Theme.red : (pct > 65 ? Theme.amber : Theme.blue)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                SkyIconTile(icon: "internaldrive.fill", tint: Theme.cyan, size: 24)
                Text(mount)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                if !dev.isEmpty {
                    Text(dev)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(Theme.dim2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.045), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7))
                        .lineLimit(1)
                }
                if !fs.isEmpty {
                    Text(fs)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.dim2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.035), in: Capsule())
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Text("\(Fmt.bytes(BackendService.double(d, "used"))) / \(Fmt.bytes(BackendService.double(d, "total")))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                Text("\(Int(pct))%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(pct > 85 ? Theme.red : (pct > 65 ? Theme.amber : Theme.txt))
                    .frame(width: 36, alignment: .trailing)
            }
            MiniBar(value: pct / 100, color: barColor, height: 6, gradient: true)
                .padding(.top, 6)
                .padding(.bottom, 7)
        }
        .padding(.top, 5)
    }
}
