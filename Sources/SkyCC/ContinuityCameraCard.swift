import SwiftUI

/// 无线连续互通相机解锁段：总开关 + 状态行。
///
/// 2026-12-06 引入（用户用桌面调试版 dylib 实测 hook 可用后要求入库）。
/// 注入原理与安全设计见 Sources/ContinuityCamera/continuity-camera.m；
/// 开关逻辑（App 侧 LaunchAgent 覆盖副本 + bootout/bootstrap）见
/// ContinuityCamera.swift —— **钉死单进程**注入，与显卡路由的全局注入
/// 通道完全解耦（2026-12-08 定案）。
///
/// 这里只提供**段落**（不带 Card 外壳），由 ControlView 用 `Card(title:)` 包起来，
/// 放在「显卡 · 独显白名单」卡上方（用户指定位置）。自带 @State：进页面读一次
/// 当前状态，不轮询；开关是 App 侧动作，不走 helper 的 XPC（提权弹窗不能堵 XPC 队列）。
struct ContinuityCameraSection: View {
    @Environment(\.hideCardSubs) private var hideCardSubs

    @State private var ccOn: Bool
    @State private var ccInfo: [String: Any] = [:]
    @State private var ccBusy = false
    @State private var ccMsg: String?

    // 首帧记忆：构造时同步读镜像，首帧即上次开关位置；plist 回读对不上时再校正
    init() {
        _ccOn = State(initialValue: UIControlPrefs.bool(UIControlPrefs.K.continuityCamera) ?? false)
    }

    private var statusText: String {
        if ccInfo["dylibPresent"] as? Bool == false {
            return "缺少 skycc-continuity.dylib —— 重装 Sky CC 后再试"
        }
        if ccBusy { return "正在应用…（重启相机协商进程）" }
        if ccOn { return ccInfo["effective"] as? String ?? "已开启" }
        return "已关闭：按系统原厂条件判定（黑苹果通常判不合格）"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用无线连续互通相机").font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.txt)
                    if !hideCardSubs {
                        Text("解锁组件钉死注入进 ContinuityCaptureAgent（唯一目标进程）：把系统 Agent 的 LaunchAgent 定义拷一份到 App 数据目录、在副本里加注入变量，再用它替换当前任务——只有这个任务带变量，gui 域全局注入通道保持为空，其他任何进程不受影响。hook 把 magic / usable / nearby 三个判定强真——本机没有 Apple 无线芯片的配对链路，原厂判定过不了，附近 iPhone 因此当不了无线相机。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.dim2)
                            .fixedSize(horizontal: false, vertical: true)
                            .cardNote()
                    }
                }
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(get: { ccOn }, set: { setMode($0) }))
                    .toggleStyle(.switch)
                    .disabled(ccBusy || ccInfo["dylibPresent"] as? Bool == false)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(ccOn ? Color.green : Theme.dim2)
                    .frame(width: 6, height: 6)
                Text(statusText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if ccBusy { ProgressView().controlSize(.small) }
            }

            if let m = ccMsg, !m.isEmpty {
                Text(m)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !hideCardSubs {
                Text("开启后自动重启系统相机协商进程，立即生效，全程无需授权、无弹窗。无持久性：副本不在任何自动加载路径，重启电脑后注入自然归零，要开就在这里再点一次。关闭时按清理流程撤任务、还原系统原版并删副本。仍需 iPhone 与本机登录同一 Apple ID 且开启蓝牙与 Wi-Fi。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim2)
                    .fixedSize(horizontal: false, vertical: true)
                    .cardNote()
            }
        }
        // 进页面读一次当前状态（这条设置只在用户点击时变，不需要轮询）
        .task { refresh() }
    }

    private func refresh() {
        let s = ContinuityCameraControl.state()
        ccInfo = s
        ccOn = (s["injected"] as? Bool) ?? false
        // 真值同步写回镜像：下次进页首帧就是它
        UIControlPrefs.set(UIControlPrefs.K.continuityCamera, ccOn)
    }

    private func setMode(_ on: Bool) {
        ccBusy = true
        ccMsg = nil
        Task {
            let r = await ContinuityCameraControl.setMode(on: on)
            ccBusy = false
            ccMsg = (r["ok"] as? Bool == true)
                ? (r["note"] as? String ?? "已应用")
                : (r["error"] as? String ?? "应用失败")
            refresh()
        }
    }
}
