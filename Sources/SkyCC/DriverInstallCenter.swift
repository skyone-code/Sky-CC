//
//  DriverInstallCenter.swift
//  驱动安装 / 卸载的进度状态中心（N 卡驱动页与网卡驱动页共用）
//
//  2026-11-22（用户报 bug）：两页的进度原来是页面自己的 @State，
//  一点别的页面，视图就被销毁、状态回到 .idle —— 后台的下载其实一直在跑，
//  回到驱动页却只剩一个「安装」按钮，再点一次还会重复下一份。
//  状态搬到窗口级单例：切页不丢，回来接着显示；也从根上挡住了「同一次安装被点两遍」。
//
//  真正干活的是 DriverInstaller / NetworkInstaller（静态函数，跑在全局队列，
//  本来就不随视图走），这里只负责把它们的回调结果存下来给界面看。
//

import SwiftUI

@MainActor
final class DriverInstallCenter: ObservableObject {
    static let shared = DriverInstallCenter()

    /// 一个驱动通道（N 卡 / 网卡）的安装进度
    struct Slot: Equatable {
        var phase: DriverInstallPhase = .idle
        /// 安装 / 卸载过程中回显的最后一行日志
        var log: String = ""
        var isUninstall = false        // 当前 phase 来自卸载流程（文案区分用）
        var uninstallDone = false      // 卸载成功后置位，卡片切到「已卸载」展示
    }

    @Published var nvidia = Slot()
    @Published var network = Slot()
    @Published var llama = Slot()      // 2026-12-11：组件卡一（Hackintosh-cuda-llama，CUDA sm_75 包）
    @Published var pytorch = Slot()    // 2026-12-13：组件卡二（Hackintosh-cuda-pytorch）
    @Published var userland = Slot()   // 2026-12-14：组件卡三（CUDA 用户态底座，llama/pytorch 链接它）
    @Published var triton = Slot()     // 2026-12-25：组件卡四（Cuda-triton，PyTorch Inductor CUDA 编译依赖）
    /// 远程发布的组件（driver-components.json 里的条目，按组件 id 分槽位）
    @Published var dynamicComponents: [String: Slot] = [:]

    /// 哪个驱动通道
    enum Kind {
        case nvidia, network, llama, pytorch, userland, triton
        case component(String)

        /// 组件 id → 槽位通道（组件卡用）
        static func from(componentId: String) -> Kind? {
            switch componentId {
            case "llama":    return .llama
            case "pytorch":  return .pytorch
            case "userland": return .userland
            case "triton":   return .triton
            default:         return nil
            }
        }
    }

    func slot(_ kind: Kind) -> Slot {
        switch kind {
        case .nvidia:   return nvidia
        case .network:  return network
        case .llama:    return llama
        case .pytorch:  return pytorch
        case .userland: return userland
        case .triton:   return triton
        case .component(let id): return dynamicComponents[id] ?? Slot()
        }
    }

    /// Slot 是 struct：center.slot(k) 取出来是副本，直接 `center.slot(k).phase = p`
    /// 写不回 @Published 属性——增删槽位一律走这两个方法（2026-12-14 组件卡三）
    func begin(_ kind: Kind, fresh: Slot) {
        switch kind {
        case .nvidia:   nvidia = fresh
        case .network:  network = fresh
        case .llama:    llama = fresh
        case .pytorch:  pytorch = fresh
        case .userland: userland = fresh
        case .triton:   triton = fresh
        case .component(let id): dynamicComponents[id] = fresh
        }
    }

    func update(_ kind: Kind, phase: DriverInstallPhase? = nil, log: String? = nil) {
        switch kind {
        case .nvidia:
            if let phase { nvidia.phase = phase }
            if let log { nvidia.log = log }
        case .network:
            if let phase { network.phase = phase }
            if let log { network.log = log }
        case .llama:
            if let phase { llama.phase = phase }
            if let log { llama.log = log }
        case .pytorch:
            if let phase { pytorch.phase = phase }
            if let log { pytorch.log = log }
        case .userland:
            if let phase { userland.phase = phase }
            if let log { userland.log = log }
        case .triton:
            if let phase { triton.phase = phase }
            if let log { triton.log = log }
        case .component(let id):
            var slot = dynamicComponents[id] ?? Slot()
            if let phase { slot.phase = phase }
            if let log { slot.log = log }
            dynamicComponents[id] = slot
        }
    }

    /// 开一次新的安装 / 卸载：清空上一次的日志与标志。
    /// 起始 phase 默认就占住「忙」，否则刚点完、第一条回调还没来的那几百毫秒里
    /// 按钮仍是可点的，连点两次会把同一份包下两遍。
    static func fresh(phase: DriverInstallPhase = .preparing,
                      isUninstall: Bool = false) -> Slot {
        Slot(phase: phase, log: "", isUninstall: isUninstall, uninstallDone: false)
    }
}
