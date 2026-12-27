//
//  NVGpuModeLink.swift
//  Sky CC —— QC71 功耗档 → 自研 NVRM 的 P-State 上限联动
//
//  QC71 官方没有独立 GPU 档位，GPU D-State 只随「系统功耗设置」联动：
//    · 高性能 / 平衡：EC 0x078B 低 3 位 = 1 → NVRM mode 1（P0 / 不设上限）
//    · 节能：        EC 0x078B 低 3 位 = 2 → NVRM mode 2（最高 P3，可继续降档）
//
//  NVRM 侧只开放 P0 / P3 两档，不包含 P5。NUC X15（INOU）的 0x078B 不属于
//  这套官方功耗档语义，调用方必须先按 ECTransport 排除 INOU。
//

import Foundation

enum NVGpuModeLink {
    static let modeSysctl = "debug.nvrm_gpumode_mode"

    /// 只接受官方两档：D-State 1 → P0，D-State 2 → 最高 P3；其它值不设策略。
    static func mode(forGpuSetting gpuSetting: UInt8) -> Int {
        switch gpuSetting & 0x07 {
        case 0x01: return 1
        case 0x02: return 2
        default: return 0
        }
    }

    static func currentMode() -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(modeSysctl, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    /// 按 EC 的 GPU D-State 同步 NVRM 模式；驱动未加载或不支持时静默忽略，
    /// 不能因为 NVRM 侧失败而影响功耗档本身的 EC 写入。
    @discardableResult
    static func apply(gpuSetting: UInt8) -> Bool {
        apply(mode: mode(forGpuSetting: gpuSetting))
    }

    @discardableResult
    static func apply(mode: Int) -> Bool {
        guard [0, 1, 2].contains(mode) else { return false }
        guard let current = currentMode() else { return false }
        if current == mode { return true }
        var value = Int32(mode)
        let rc = sysctlbyname(modeSysctl, nil, nil, &value, MemoryLayout<Int32>.size)
        if rc != 0 {
            trace("NVGpuModeLink: write \(modeSysctl)=\(mode) failed rc=\(rc)")
            return false
        }
        return true
    }
}

// MARK: - 系统唤醒后按当前 EC 值重新同步

/// helper 用 dispatchMain() 跑主循环，没有 main RunLoop；这里单起一个线程
/// 挂 IORegisterForSystemPower，唤醒完成时读一次 EC 0x078B 再套 NVRM 模式。
/// 睡眠相关消息照常 IOAllowPowerChange，不阻挡系统睡眠。
final class NVGpuModeWakeObserver {
    static let shared = NVGpuModeWakeObserver()

    // IOMessage.h: iokit_common_msg(0x270/0x280/0x300) = sys_iokit(0xE0000000) | message
    private let canSystemSleep: UInt32 = 0xE0000270
    private let systemWillSleep: UInt32 = 0xE0000280
    private let systemHasPoweredOn: UInt32 = 0xE0000300

    private var rootPort: io_connect_t = 0
    private var portRef: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let t = Thread { [weak self] in self?.runLoop() }
        t.name = "com.skycc.nv-gpumode-wake"
        t.start()
    }

    private func runLoop() {
        let callback: IOServiceInterestCallback = { refcon, _, messageType, messageArgument in
            guard let refcon else { return }
            let observer = Unmanaged<NVGpuModeWakeObserver>.fromOpaque(refcon).takeUnretainedValue()
            observer.handle(messageType: messageType, messageArgument: messageArgument)
        }
        var notifier: io_object_t = 0
        var port: IONotificationPortRef?
        let root = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(),
                                            &port, callback, &notifier)
        guard root != 0, let port else { return }
        rootPort = root
        portRef = port
        self.notifier = notifier
        if let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, CFRunLoopMode.defaultMode)
        }
        CFRunLoopRun()
    }

    private func handle(messageType: UInt32, messageArgument: UnsafeMutableRawPointer?) {
        switch messageType {
        case canSystemSleep, systemWillSleep:
            if let arg = messageArgument {
                IOAllowPowerChange(rootPort, Int(bitPattern: arg))
            }
        case systemHasPoweredOn:
            DispatchQueue.global(qos: .utility).async {
                // 给 EC 和显示栈一点恢复时间；读的是当前 EC 真值，不依赖缓存。
                usleep(300_000)
                if FanControl.kextLoaded() {
                    _ = FanControl.shared.syncNVGpuModeFromEC()
                }
            }
        default:
            break
        }
    }
}
