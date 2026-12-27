import Foundation
import Darwin
import IOKit

/// AirportItlwm 的 AWDL 全局硬门控控制通道（只读状态 + 立即生效切换）。
///
/// 驱动侧：AirportItlwmV2.cpp 的 IOService user client，type = 'ITLB'。
/// selector 0 = set(AWDLForceOff)，selector 1 = get(AWDLForceOff)。
///
/// 只靠 `ifconfig awdl0 down` 只改系统接口标志，驱动调度器仍可能跑 AWDL；
/// 所以「立即生效」由 App 直接调 IOKit 门控驱动，再由管理员脚本同步 awdl0 接口。
enum AWDLControl {
    private static let userClientType: UInt32 = 0x49544c42 // 'ITLB'

    private struct Driver {
        let service: io_service_t
        let connection: io_connect_t
    }

    private static func openDriver() -> Driver? {
        guard let matching = IOServiceMatching("AirportItlwm") else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        var connection: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, userClientType, &connection)
        guard kr == KERN_SUCCESS, connection != 0 else {
            IOObjectRelease(service)
            return nil
        }
        return Driver(service: service, connection: connection)
    }

    private static func close(_ d: Driver) {
        IOServiceClose(d.connection)
        IOObjectRelease(d.service)
    }

    /// 驱动是否存在且提供 AWDL 控制通道（只读探测，不改状态）。
    static func isAvailable() -> Bool {
        guard let d = openDriver() else { return false }
        close(d)
        return true
    }

    /// 读取驱动当前 AWDLForceOff；驱动未加载或旧版无 user client 时返回 nil。
    static func driverForceOff() -> Bool? {
        guard let d = openDriver() else { return nil }
        defer { close(d) }
        var value: UInt64 = 0
        var count: UInt32 = 1
        let kr = IOConnectCallScalarMethod(d.connection, 1, nil, 0, &value, &count)
        guard kr == KERN_SUCCESS, count >= 1 else { return nil }
        return value != 0
    }

    /// 立即切换驱动的 AWDLForceOff（非 root 可调用）。
    static func setDriverForceOff(_ off: Bool) -> (ok: Bool, reason: String) {
        guard let d = openDriver() else {
            return (false, "未检测到 AirportItlwm 驱动控制通道")
        }
        defer { close(d) }
        var input: UInt64 = off ? 1 : 0
        // dispatch 规定 selector 0 的输出个数为 0；传输出缓冲会因数量不匹配被拒。
        let kr = IOConnectCallScalarMethod(d.connection, 0, &input, 1, nil, nil)
        guard kr == KERN_SUCCESS else {
            return (false, "驱动拒绝切换 AWDL（IOKit 0x\(String(kr, radix: 16))）")
        }
        return (true, "")
    }

    /// 系统是否已经创建 awdl0 接口（只读，无需提权）。
    static func awdl0Exists() -> Bool {
        if_nametoindex("awdl0") > 0
    }
}
