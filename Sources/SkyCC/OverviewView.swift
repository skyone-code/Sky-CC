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
            VStack(alignment: .leading, spacing: 14) {
                if !backend.kextLoaded { KextBanner() }
                // 机型 hero 条（原性能页顶部，用户要求挪来本页最上方）
                header
                // 机型 hero 条（2026-11-14 用户要求：放在页标题之下、身份卡之上）
                MonitorHeroBar()
                // 设备 / 本机两张身份卡（内部双列）；系统与启动参数已迁设置页底部
                SystemIdentitySection()
                // 2026-12-14（用户要求）：风扇 / 电池两卡迁去「性能监测」页，本页只剩存储
                diskCard
            }
            .padding(22)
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

    private var header: some View {
        PageHeader(
            title: "概览",
            sub: "设备 · 存储",
            trailing: {
                LiveBadge(connected: store.connected,
                          updatedAt: store.updatedAt,
                          ms: store.snapshotMs)
            })
    }

    // MARK: - 存储（自「性能」页整体迁入，代码未改）

    private var diskCard: some View {
        Card(title: "存储",
                    trailing: { Chip(text: "\(store.disks.count) 个卷", color: Theme.green) }) {
            VStack(alignment: .leading, spacing: 12) {
                if store.disks.isEmpty {
                    Text("读取中…").font(.system(size: 12.5)).foregroundStyle(Theme.dim)
                } else {
                    ForEach(Array(store.disks.enumerated()), id: \.offset) { _, d in
                        volumeRow(d)
                    }
                }
                Divider().overlay(Theme.line)
                // 2.7.1：逐盘 SMART（用户要求两块盘的都在这一块里）
                ForEach(Array(smartList.enumerated()), id: \.offset) { _, e in
                    smartBlock(e)
                }
            }
        }
    }

    /// 逐盘 SMART 条目（后端 smartList()）；未覆盖的盘会带 covered=false
    private var smartList: [[String: Any]] {
        (BackendService.array(store.overview, "smart") as? [[String: Any]]) ?? []
    }

    private func smartBlock(_ e: [String: Any]) -> some View {
        let ok = BackendService.bool(e, "ok") ?? false
        let covered = BackendService.bool(e, "covered") ?? false
        let bsd = BackendService.string(e, "bsd") ?? "—"
        let model = BackendService.string(e, "model") ?? ""
        let temp = BackendService.double(e, "temperature_c")
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: ok ? "checkmark.seal.fill" : "minus.circle")
                    .font(.system(size: 10.5))
                    .foregroundStyle(ok ? Theme.green : Theme.dim2)
                // 2.7.5：带上型号（OV NVME SSD 1TB P300 / SKHynix_HFS512GDE9X084N），
                // 一眼能分清是哪块盘
                Text(model.isEmpty ? "\(bsd) · NVMe SMART" : "\(bsd) · \(model)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.dim2)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if ok {
                    Text("\(Fmt.celsius(temp))℃")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(store.tempColor(temp ?? 0))
                } else {
                    Text(covered ? "读取失败" : "未覆盖")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dim2)
                }
            }
            if ok {
                FieldGrid(rows: [
                    ("可用备件", "\(BackendService.int(e, "available_spare") ?? 0)%"),
                    ("已用寿命", "\(BackendService.int(e, "percentage_used") ?? 0)%"),
                    ("累计读取", Fmt.bytes((BackendService.double(e, "data_units_read") ?? 0) * 512_000)),
                    ("累计写入", Fmt.bytes((BackendService.double(e, "data_units_written") ?? 0) * 512_000)),
                ], columns: 2)
            } else {
                Text(BackendService.string(e, "error") ?? "读取中…")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func volumeRow(_ d: [String: Any]) -> some View {
        let pct = Double(BackendService.int(d, "percent") ?? 0)
        let rk = BackendService.double(d, "read_kbs") ?? 0
        let wk = BackendService.double(d, "write_kbs") ?? 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(BackendService.string(d, "mount") ?? "—")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.txt)
                    .lineLimit(1)
                Text(BackendService.string(d, "device") ?? "")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(Theme.dim2)
                Spacer(minLength: 6)
                Text("\(Fmt.bytes(BackendService.double(d, "used"))) / \(Fmt.bytes(BackendService.double(d, "total")))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Theme.dim)
                Text("\(Int(pct))%")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(pct > 85 ? Theme.red : (pct > 65 ? Theme.amber : Theme.txt))
                    .frame(width: 34, alignment: .trailing)
            }
            MiniBar(value: pct / 100,
                    color: pct > 85 ? Theme.red : (pct > 65 ? Theme.amber : Theme.cyan),
                    height: 5)
            HStack(spacing: 10) {
                Text("↓ \(Fmt.rate(rk))").font(.system(size: 9.5).monospacedDigit()).foregroundStyle(Theme.dim2)
                Text("↑ \(Fmt.rate(wk))").font(.system(size: 9.5).monospacedDigit()).foregroundStyle(Theme.dim2)
                Spacer(minLength: 0)
                Text(BackendService.string(d, "fstype") ?? "")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.dim2)
            }
        }
    }
}
