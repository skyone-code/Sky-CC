import Foundation
import Darwin

/// NullMoth 新监控接口（NVML/NVMTL metrics）的轻量桥接。
///
/// 驱动包把 `nvmtl_metrics.c` 编进了 `/Library/NullMoth/nvml/libnvidia-ml.dylib`，
/// 除了 NVML 兼容函数，还导出了 `nvmtl_snapshot_json()`：把同一份 RUSD/NVAccel
/// 遥测（优先读 `debug.nvgpu_*` 毫瓦级 sysctl）序列化成一个 JSON 对象。
/// 这里用 dlopen/dlsym 动态取这个符号，不需要在构建时硬链接驱动包；
/// 旧驱动没有这个符号或没装库时返回 nil，由调用方回退旧的 IORegistry 路径。
enum NVMTLBridge {

    private typealias SnapshotJSONFn = @convention(c) (UnsafeMutablePointer<CChar>?, Int) -> Int32

    private static let lock = NSLock()
    private static var loaded = false
    private static var snapshotFn: SnapshotJSONFn?

    private static let candidatePaths = [
        "/Library/NullMoth/nvml/libnvidia-ml.dylib",
        "/usr/local/lib/libnvidia-ml.dylib",
    ]

    /// 返回一次遥测快照；新接口不可用或驱动未加载时返回 nil。
    static func snapshot() -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        if !loaded { loadLocked() }
        guard let fn = snapshotFn else { return nil }

        var cap = 4096
        for _ in 0..<2 {
            var buf = [CChar](repeating: 0, count: cap)
            let n = buf.withUnsafeMutableBufferPointer { b in
                fn(b.baseAddress, cap)
            }
            if n < 0 { return nil }
            let needed = Int(n)
            if needed >= cap {
                cap = max(cap * 2, needed + 1)
                continue
            }
            let data = buf.withUnsafeBytes { Data($0.prefix(needed)) }
            guard let obj = try? JSONSerialization.jsonObject(with: data),
                  let dict = obj as? [String: Any] else { return nil }
            return dict
        }
        return nil
    }

    private static func loadLocked() {
        loaded = true
        for path in candidatePaths {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { continue }
            if let sym = dlsym(handle, "nvmtl_snapshot_json") {
                snapshotFn = unsafeBitCast(sym, to: SnapshotJSONFn.self)
                return
            }
            dlclose(handle)
        }
    }
}
