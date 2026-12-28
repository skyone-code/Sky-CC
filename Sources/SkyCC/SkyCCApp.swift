import SwiftUI
import ServiceManagement
import AppKit
import Carbon

/// 主窗口修改了亮度/散热等设置后广播，菜单栏据此刷新显示。
/// MenuBarExtra 的 content 在 macOS 上常驻内存，不会自动跟随主窗口的状态变化，
/// 必须显式通知（这是「菜单栏显示与实际不符」bug 的修复核心之一）。
extension Notification.Name {
    static let skyCCStateChanged = Notification.Name("SkyCCStateChanged")
    /// 请求把主窗口叫出来（后台静默启动时，用户双击 app 或点菜单栏「打开控制台」）
    static let skyCCShowMain = Notification.Name("SkyCCShowMain")
    /// 请求切到某个标签页（object 传 Page.rawValue）。
    /// 2.8.3：控制页的「去灯效页」按钮（海岸灯搬去灯效页后留的入口）用它跳转。
    static let mcGotoPage = Notification.Name("SkyCCGotoPage")
    /// **跨进程**：第二个实例被单实例锁挡住时，用它请已在运行的实例把主窗口叫出来。
    /// 必须走 DistributedNotificationCenter（本地 NotificationCenter 出不了进程）。
    static let mcShowMainFromOther = Notification.Name("SkyCCShowMainFromOther")
}

/// Bundle 版本号（侧边栏头部与「系统 → 版本」卡共用）
enum AppVersion {
    static var short: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "—"
    }
    static var build: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "—"
    }
    /// 硬件后端形态：2.5.0 起为进程内原生服务（无 Python 子进程）。
    static var backend: String {
#if SKYCC_UI_PREVIEW
        if UIPreview.isActive { return "纯界面预览（不连接硬件）" }
#endif
        return "原生（进程内服务）"
    }
}

/// 激活策略：Info.plist 里 LSUIElement=1（agent，默认无 Dock、无主菜单）。
/// 主窗口打开时切 .regular → 左上角出现「Sky CC」菜单（关闭/退出等齐全）；
/// 窗口关掉再切回 .accessory → 退回纯菜单栏常驻，不占 Dock。
/// （2026-10-19 修：用户反馈打开控制台后菜单栏没有程序名和关闭菜单）
enum AppPolicy {
    static func toRegular() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        // 2.7.8：setActivationPolicy 会重新向 WindowServer 注册进程，把已挂上的
        // Carbon 热键打掉 —— 每次改完策略必须重挂，否则触控板手势会静默失效
        if !UIPreview.isActive { GestureHotkey.shared.reregister(reason: "toRegular") }
        hideWindowTitle()
    }

    /// 2026-11-15 用户要求：窗口标题栏的「Sky CC」文字去掉（每页顶上都顶着，不好看）。
    /// 只藏文字（titleVisibility = .hidden），标题栏本身保留 —— 拖拽区和红绿灯不受影响。
    /// 每次切回 regular 都刷一遍，防止 SwiftUI 重建窗口后失效。
    static func hideWindowTitle() {
        for w in NSApp.windows where !(w is NSPanel) && w.title == "Sky CC" {
            w.titleVisibility = .hidden
        }
    }
    static func toAccessory() {
        if NSApp.activationPolicy() != .accessory { NSApp.setActivationPolicy(.accessory) }
        if !UIPreview.isActive { GestureHotkey.shared.reregister(reason: "toAccessory") }
    }
    /// 把 app 叫到前台。macOS 14 起 `activate(ignoringOtherApps:)` 已废弃且无效。
    static func activateApp() {
        NSApp.activate()
    }

    /// 主窗口判定：有标题栏（弹窗面板/悬浮件都没有）、可见、宽度够大。
    /// 2026-11-16 修「点打开控制台连窗口都不出现」：旧判定只看「非 NSPanel + 宽 >400」
    /// —— 但 MenuBarExtra .window 风格的弹窗也是普通窗口，弹窗开着时点按钮，
    /// 弹窗自己就被误判成「主窗口已在」，openWindow 被跳过。加 .titled 过滤
    /// （主窗口有标题栏，弹窗没有）杜绝误判。
    static func isMainWindow(_ w: NSWindow) -> Bool {
        !(w is NSPanel) && w.styleMask.contains(.titled) && w.isVisible && w.frame.width > 400
    }
    static var noMainWindow: Bool {
        !NSApp.windows.contains(where: isMainWindow)
    }

    /// 把主窗口叫到最前端（2026-11-16 用户反馈：菜单栏弹窗点「打开控制台」没反应）。
    /// 根因：按钮跑在 MenuBarExtra 的 .window 弹窗里，点击时 app 是 accessory 且
    /// **未激活**；紧接着弹窗关闭、焦点转移，`NSApp.activate()`（macOS 14+ 协作式
    /// 激活）在这种时机拿不到前台 —— 窗口建出来也压在别的 app 后面。
    /// 修法：异步等弹窗关完再行动；窗口没建出来（openWindow 是异步的）就多等几拍；
    /// 置顶用 `orderFrontRegardless()`——**app 不活跃也能把窗口放到最上层**，
    /// 不依赖 activate 成功。
    static func raiseMainWindow(attempt: Int = 0) {
        guard attempt < 8 else { return }          // ~1s 还没见窗口就放弃，别死循环
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            if noMainWindow {
                raiseMainWindow(attempt: attempt + 1)   // openWindow 还没建完，再等一拍
                return
            }
            toRegular()
            NSApp.activate()
            for w in NSApp.windows where isMainWindow(w) {
                w.makeKeyAndOrderFront(nil)
                w.orderFrontRegardless()
            }
        }
    }

    /// 请求把主窗口叫出来：发送 `.skyCCShowMain` 让常驻的 MenuBarLabel 调 `openWindow`；
    /// 启动早期 label 可能还没挂上监听，所以窗口没出现时隔一下重发，直到出现或超时。
    static func requestShowMainWindow(attempt: Int = 0) {
        guard attempt < 4 else { return }
        NotificationCenter.default.post(name: .skyCCShowMain, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if noMainWindow {
                requestShowMainWindow(attempt: attempt + 1)
            } else {
                raiseMainWindow()
            }
        }
    }

    /// 关掉启动时 SwiftUI 自动建出来的主窗口（macOS 14 兜底，见 AppDelegate）
    static func closeMainWindows() {
        for w in NSApp.windows where !(w is NSPanel) && w.styleMask.contains(.titled) && w.frame.width > 400 {
            w.orderOut(nil)
            w.close()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 本次进程是否由登录项（开机自启动）拉起。
    /// 登录项启动保持纯后台、不亮窗也不做远程尝鲜检测；用户手动打开才亮主窗口。
    private(set) static var launchedAsLoginItem = false

    private static func detectLoginItemLaunch() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        guard event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        // 登录项标记在 keyAEPropData 参数的枚举值里，不是单独的 'logi' 参数。
        // 之前按 paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) 查恒为 nil，
        // 导致登录项启动被误判成手动打开，0.2s 后把主窗口叫出来。
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?
            .enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// 单实例闸门。**必须在这里**（窗口还没建出来的时刻）：以前放在
    /// `BackendService.start()` 里太晚，第二个进程的界面已经画到屏幕上了 ——
    /// 用户实测「退出控制台再打开，出现两个控制台」。
    func applicationWillFinishLaunching(_ notification: Notification) {
        if UIPreview.isActive { return }
        let args = CommandLine.arguments
        // 2026-11-17（MacConsole → SkyCC）：新 bundle id 在系统眼里是全新 app。
        // 先把旧的 UserDefaults / 数据目录 / com.macconsole.helper 搬过来并摘干净，
        // 否则后面读设置全是默认值，旧 helper 还会和新 helper 抢 EC。
        // 必须早于单实例闸门与任何 UIControlPrefs 读取。
        if !args.contains("--unregister-all") && !args.contains("--unregister-helper") {
            SkyCCMigrator.runIfNeeded()
        }
        // 卸载器的命令行模式要在「app 正开着」的时候也能跑，既不能抢锁退场，
        // 更不能顺手把正在跑的实例窗口叫出来。
        if args.contains("--unregister-all") || args.contains("--unregister-helper") { return }
        // 区分「登录项静默拉起」和「用户手动打开」：只有前者允许不亮主窗口。
        Self.launchedAsLoginItem = Self.detectLoginItemLaunch()
        // --ui-shots 时 InstanceLock 内部会自动跳过（UIShot 见 Tools/UIShot.swift）
        InstanceLock.claimOrHandOff()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 个别系统版本到 didFinish 阶段才拿得到当前 AppleEvent，这里再兜一次。
        if !Self.launchedAsLoginItem {
            Self.launchedAsLoginItem = Self.detectLoginItemLaunch()
        }
        if UIPreview.isActive {
            AppAppearance.current.apply()
            DispatchQueue.main.async { AppPolicy.toRegular(); NSApp.activate(ignoringOtherApps: true) }
            Task { @MainActor in
                await BackendService.shared.start()
                await BackendService.shared.checkKext()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                AppPolicy.raiseMainWindow()
            }
            return
        }
        // 卸载器用：一次清掉**全部** SMAppService 注册。
        // 这些记录在系统的后台任务数据库里，光 bootout 进程、删 LaunchAgents 里的
        // plist 都清不掉；不注销的话「系统设置 → 通用 → 登录项」会留下幽灵条目。
        //   ① com.skycc.helper     后台硬件守护（LaunchAgent）
        //   ② com.skycc.autostart  静默启动（2.8.15 已废，打包时已移除该 plist）
        //   ③ mainApp                   旧「开机自启动」登录项（macOS 13+）
        // ② 只能在本 bundle 还带着那份 plist 时走 SMAppService 注销（老版本升级场景），
        // 见 LegacyAutostart 的注释。
        if CommandLine.arguments.contains("--unregister-all") {
            var out: [String] = []
            if #available(macOS 13.0, *) {
                let helper = SMAppService.agent(plistName: mcHelperAgentPlist)
                do { try helper.unregister(); out.append("helper=已注销") }
                catch { out.append("helper=\(error.localizedDescription)") }

                out.append(LegacyAutostart.unregisterRegistration())

                do { try SMAppService.mainApp.unregister(); out.append("mainApp=已注销") }
                catch { out.append("mainApp=\(error.localizedDescription)") }
            } else {
                out.append("macOS < 13，无 SMAppService 注册")
            }
            out.append("autostart-残留: " + LegacyAutostart.cleanLeftovers())
            print("unregister-all: " + out.joined(separator: " | "))
            exit(0)
        }
        // 卸载器用：只注销后台 helper 的 LaunchAgent 注册（保留兼容旧脚本）
        if CommandLine.arguments.contains("--unregister-helper") {
            let svc = SMAppService.agent(plistName: mcHelperAgentPlist)
            do {
                try svc.unregister()
                print("helper 已注销，status=\(svc.status.rawValue)")
            } catch {
                print("helper 注销失败：\(error.localizedDescription)")
            }
            exit(0)
        }
        // 2.8.11：登录项自愈（避免开机拉起两个实例）
        if #available(macOS 13.0, *) { AutostartHeal.run() }
        // v2.4.3：恢复用户选的外观（浅色/深色/随系统，默认随系统）
        AppAppearance.current.apply()
        // 2.8.15：静默启动已删除，常规进入 regular 策略
        // 2026-10-25：改为「登录项启动 = 纯后台」。之前这里无条件 toRegular()，
        // 开机时会在 Dock 里挂一个图标、还把主窗口顶到前面 —— 用户要的是无感后台。
        // 现在启动一律 .accessory（无 Dock、无应用菜单），主窗口只在被显式打开时出现。
        DispatchQueue.main.async { AppPolicy.toAccessory() }
        // 2026-11-23（用户定案）：静默启动恒定生效、不做设置项（用户原话
        // 「不要开关 就只需要一个开机自启动就行」）。行为：
        //   · 登录项启动连窗口都不建（.defaultLaunchBehavior(.suppressed)，见 body），
        //     也不做远程尝鲜检测；
        //   · 用户双击 / Spotlight / open 手动打开时，必须显式把主窗口叫出来，
        //     不能因为 suppressed 就一直静默后台。
        // 判据用 AppleEvent 的 kAELaunchedAsLogInItem（登录项启动才会带），
        // 不再靠「0.2s 时有没有窗口」猜：suppressed 下手动启动同样可能没有窗。
        let loginLaunch = Self.launchedAsLoginItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if loginLaunch {
                AppPolicy.closeMainWindows()
            } else {
                AppPolicy.requestShowMainWindow()
            }
        }
        // 菜单栏监控图标（AppKit 状态项，Stats 同款）：开关在「系统」页
        MenuBarMonitors.shared.start()
        // 音频增强总开关持久化：应用启动完成即恢复，不依赖主窗口是否打开（登录项静默启动同样生效）
        AudioEnhanceModel.shared.restoreSavedStateIfNeeded()
        // 2.7.8：接管触控板左上角双击手势（固件合成 Ctrl+Cmd+F13，见 GestureHotkey.swift）
        // 必须常驻后台也能生效 —— 所以放在 delegate 而不是某个页面的 onAppear 里
        GestureHotkey.shared.start()
        // v2.5.x：服务随 app 启动即激活，不依赖主窗口弹出。
        // 否则开机自启（LSUIElement agent，主窗口不自动打开）后不点开界面，
        // helper 连接与菜单栏实时数据都不激活。start()/attach() 内部已幂等，
        // 主窗口 onAppear 再调一次也安全。
        Task { @MainActor in
            await BackendService.shared.start()
            await BackendService.shared.checkKext()
            // 2.8.12：kext 状态看门狗（未加载 2s / 已加载 20s）。用户装完 kext
            // 不必重启 app，界面自己从「需要 SkyCCEC.kext」变成可用。
            BackendService.shared.startKextWatch()
            MonitorStore.shared.attach(BackendService.shared)
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if AppPolicy.noMainWindow { AppPolicy.toAccessory() }
            }
        }
    }
    /// 退出流程是否已经启动（防止 terminateLater 期间再被问一次）
    private var shuttingDown = false

    /// 退出统一收口（2026-11-13 用户要求）：点「退出控制台」、Cmd+Q、Dock 退出，
    /// 全都先让 helper 把硬件交还干净再放行 —— 停曲线、放 `0x751` 档位、
    /// 清 `0x741` bit0，然后 helper 自己 `exit(0)`（plist 已改成 SuccessfulExit=false，
    /// 正常退出不会被 launchd 拉回来）。
    ///
    /// 必须用 `terminateLater`：这一步要过 XPC，是异步的；同步阻塞主线程会让
    /// 退出时界面卡住、Dock 图标转圈。`shutdownAll()` 自带 4 秒超时，
    /// helper 没响应也不会把 app 挂死在这里。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if UIPreview.isActive { return .terminateNow }
        if shuttingDown { return .terminateNow }
        shuttingDown = true
        Task {
            await BackendService.shared.shutdownAll()
            await MainActor.run { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    /// 关窗口不退出（菜单栏继续常驻）
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 退出前停掉键盘「软件动画」的推帧线程（霓虹/堆叠/冲击）。
    ///
    /// 原厂退出时键盘 RGB 是**不动**的（停在最后一帧），但推帧线程必须先死，
    /// 否则退出瞬间还可能往 HID 塞进半帧，画面停在撕裂状态。
    func applicationWillTerminate(_ notification: Notification) {
        if !UIPreview.isActive { APEffectEngine.shared.stop() }
    }

    /// 静默启动时主窗口不存在，用户双击 app 图标 / 从 Dock 唤起要把窗口叫出来。
    /// 真正建窗口的动作在 MenuBarLabel 里（它常驻，能拿到 openWindow 环境值）。
    /// 不看 hasVisibleWindows：菜单栏弹窗等可见窗口也可能让 flag 为 true，导致不唤主窗。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppPolicy.requestShowMainWindow()
        return true
    }
}

/// 登录项自愈（2.8.11）
///
/// 2.8.15：静默启动功能删除，`com.skycc.autostart` 这条 agent 不再使用。
/// P2 清理：bundle 里也不再生成那份 plist（见 build-swift.sh）。
///
/// 清理因此分成两条腿：
///   · **SMAppService 注册** —— 只能寻址本 bundle `Contents/Library/LaunchAgents/`
///     里真实存在的 plist。所以老包（≤2.8.15）升级上来时还能正常注销；新包没有
///     这份文件，注册库里若还留着幽灵条目只能由用户在「登录项」里手删。
///   · **磁盘 / launchd 残留** —— 不依赖 plist 是否存在，随时可清。
enum AutostartHeal {
    @available(macOS 13.0, *)
    static func run() {
        let reg = LegacyAutostart.unregisterRegistration()
        let left = LegacyAutostart.cleanLeftovers()
        if reg != "autostart=未注册" || left != "无残留" {
            print("[autostart] \(reg)｜残留清理：\(left)")
        }
    }
}

/// 已废弃的「静默启动」LaunchAgent（`com.skycc.autostart`）清理
enum LegacyAutostart {
    static let label = "com.skycc.autostart"
    static let plistName = "com.skycc.autostart.plist"

    /// 本 bundle 里是否还带着那份 plist（P2 清理后恒为 false）
    static var bundled: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchAgents/\(plistName)").path)
    }

    /// 注销系统注册。plist 不在包里时**不能**调这个 API —— 返回说明字符串代替。
    @available(macOS 13.0, *)
    static func unregisterRegistration() -> String {
        guard bundled else { return "autostart=无（打包时已移除该 plist）" }
        let agent = SMAppService.agent(plistName: plistName)
        guard agent.status != .notRegistered else { return "autostart=未注册" }
        do {
            try agent.unregister()
            return "autostart=已注销"
        } catch {
            return "autostart=\(error.localizedDescription)"
        }
    }

    /// 清 launchd 运行态与磁盘上的旧 plist（旧 autostart.sh 写过三个名字）。
    /// 走 NativeProc：launchctl 卡住不能让进程无界等待。
    @discardableResult
    static func cleanLeftovers() -> String {
        let uid = getuid()
        _ = NativeProc.runCapture("/bin/launchctl", ["bootout", "gui/\(uid)/\(label)"])
        _ = NativeProc.runCapture("/bin/launchctl", ["disable", "gui/\(uid)/\(label)"])

        let dir = ("~/Library/LaunchAgents" as NSString).expandingTildeInPath
        var removed: [String] = []
        for name in ["\(label).plist", "\(label).plist.disabled", ".\(label).plist.tmp"] {
            let p = "\(dir)/\(name)"
            if FileManager.default.fileExists(atPath: p),
               (try? FileManager.default.removeItem(atPath: p)) != nil {
                removed.append(name)
            }
        }
        return removed.isEmpty ? "无残留" : "已删 " + removed.joined(separator: "、")
    }
}

/// 程序入口：带 --nvprobe 参数 = NV 编解码探针子进程模式（体检中心 NVDEC 卡用，
/// 输出 KEY=VALUE 即退）；正常启动走 SwiftUI 主程序。
@main
struct SkyCCEntry {
    static func main() {
        if CommandLine.arguments.contains("--nvprobe") {
            NVProbeMain.run()
            exit(0)
        }
        SkyCCApp.main()
    }
}

struct SkyCCApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var backend = BackendService.shared
    @State private var store = MonitorStore.shared
    // 皮肤中心（2026-11-15）：页面背景更换，设置页改配色/图片后全页面即时跟随
    @StateObject private var skin = SkinCenter.shared

    // 菜单栏监控项开关（Stats 式：每项一个图标 + 实时数值）

    var body: some Scene {
        // 主窗口：关闭后 app 不退出，继续在菜单栏后台运行；
        // 重新打开走菜单栏图标的「打开控制台」（openWindow id: main）
        //
        // 2026-11-23（用户要求，Clash Plus 同款静默启动）：登录项拉起时**连窗口都不建**，
        // 消灭「先画出来、0.2s 后收掉」的那一下闪现。`.defaultLaunchBehavior(.suppressed)`
        // 需要 macOS 15+（部署目标已随之从 14.0 上调到 15.0，见 build-swift.sh 注释）：
        // 系统后台拉起（登录项）不呈现窗口；用户显式打开（双击/Spotlight）照常亮窗。
        // AppDelegate 里 0.2s 的判定保留：macOS 15+ 上登录项启动它收的是一个不存在的窗（空操作），
        // 双击等显式启动场景仍然走 .skyCCShowMain 补亮。
#if SKYCC_UI_PREVIEW
        mainWindow
#else
        mainWindow
            .defaultLaunchBehavior(.suppressed)
        // 菜单栏常驻图标：窗口关掉后控制台仍在后台运行，硬件状态实时可见
        MenuBarExtra {
            MenuBarView()
                .environmentObject(backend)
                .environment(store)
        } label: {
            // MenuBarLabel 只订阅 ConnectionFlag，不需要注入 MonitorStore
            MenuBarLabel()
        }
        // window 风格：面板是独立小窗口，SwiftUI 控件原生渲染。
        // 默认 .menu 风格把控件强行压成 NSMenuItem——Slider 缩成一截、
        // HStack 间距错乱（2026-10-17 v2.3.1 截图实锤），不可用。
        .menuBarExtraStyle(.window)
        // 2026-11-18（用户要求）：默认关于面板太简陋 → 替换为自定义关于窗口
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 Sky CC") { AboutWindowPresenter.show() }
            }
        }
#endif

    }

    // 主窗口场景。
    //
    // **2.8.15 之前这里是 `WindowGroup(id:)` —— 那是「万能开窗器」**：
    // 每调一次 `openWindow(id: "main")` 就新建一个窗口，哪怕已经有一个在。
    // 双击 app 启动时 SwiftUI 先建好一个窗口，接着
    // `applicationDidFinishLaunching` 里那句 0.2s 后的 `.skyCCShowMain`
    // 又 openWindow 一次 —— 结果就是「退出控制台再打开，眼前两个控制台」。
    // `Window`（macOS 13+）天生单例：已存在时 openWindow 只会把它叫到前面。
    private var mainWindow: some Scene {
        Window("Sky CC", id: "main") {
            RootView()
                .environmentObject(backend)
                .environment(store)
                .environmentObject(skin)
                // 窗口最小尺寸改用 AppKit 的 minSize 设置（见 RootView 的
                // WindowMinContentSizeSetter）。这里不要用 SwiftUI 的 frame(minWidth:)：
                // 它会干扰 NavigationSplitView 的侧栏展开动画，导致详情列先保持旧宽度
                // 被向右推、右侧溢出，动画结束后才缩回。
                .onAppear {
                    Task { await backend.start() }
                    Task { await backend.checkKext() }
                    store.attach(backend)
                    // 主窗口可见 → 切回 regular，菜单栏出现程序名/关闭/退出
                    AppPolicy.toRegular()
                    AppPolicy.activateApp()
                    // 2026-11-17（MacConsole → SkyCC）：刚搬完家的那一次，提醒一句。
                    // 开机自启走 SMAppService.mainApp，是按 bundle id 绑定的 ——
                    // 域名一换，原来那条注册对新 app 不再生效，用户会以为「自启失灵」。
                    if SkyCCMigrator.consumeMigrationNotice() {
                        ToastCenter.shared.show("设置已从旧版本迁移 · 若原先开启过「开机自动启动」，请到设置里重新打开一次")
                    }
                }
                // 2026-11-08（性能）：窗口收起来（隐藏 / 最小化）时把轮询降到 5 秒。
                // 常驻菜单栏不需要每秒拉一次全量快照 —— 那是白白烧 CPU。
                .onReceive(NotificationCenter.default.publisher(
                    for: NSApplication.didHideNotification)) { _ in
                    store.setWindowVisible(false)
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: NSApplication.didUnhideNotification)) { _ in
                    store.setWindowVisible(true)
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: NSWindow.didMiniaturizeNotification)) { _ in
                    store.setWindowVisible(false)
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: NSWindow.didDeminiaturizeNotification)) { _ in
                    store.setWindowVisible(true)
                }
                // 2026-11-07（性能）：被别的窗口完全遮住也算「看不见」。
                // 之前只认隐藏 / 最小化，窗口丢在后台被盖住时仍按 3 秒全量刷新，
                // 每拍都要把整棵视图树重排一次（sample 里就是 NSWindow
                // updateConstraintsIfNeeded → NSISEngine 求解），而屏幕上一个像素都看不见。
                // 这里按「有没有任意一个可成为主窗口的窗口真正露在屏幕上」判定，
                // 菜单栏面板等附属窗口不参与，避免开合弹出面板时误判。
                .onReceive(NotificationCenter.default.publisher(
                    for: NSWindow.didChangeOcclusionStateNotification)) { _ in
                    let shown = NSApp.windows.contains {
                        $0.canBecomeMain && $0.isVisible && !$0.isMiniaturized
                            && $0.occlusionState.contains(.visible)
                    }
                    store.setWindowVisible(shown)
                }
        }
        // 2026-11-18（用户定案「两态标题栏必须同模」+ 修「玻璃开着重启标题栏失效」）：
        // .titleBar 出生是标准标题栏，玻璃态靠运行时插 fullSizeContentView —— 事后
        // 插掩模时 SwiftUI 布局/安全区不跟着刷新，重启恢复玻璃时标题带就露底
        // （手动切换没事是因为窗口已活跃、布局会重算）。改 .hiddenTitleBar：
        // 窗口从出生起就是 fullSizeContentView + 透明标题栏，两态同一结构，
        // 玻璃只切窗口本体透明度，无事后补丁、无竞态。.titled 仍在，isMainWindow
        // 谓词（靠 .titled 区分弹窗）不受影响；标题文字隐藏（侧边栏已有 logo）。
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
    }
}


// MARK: - 菜单栏图标（风扇 + CPU 温度）
/// 菜单栏主图标：app 图标里的「S」飘带。2026-11-14（用户要求）新增三风格可选：
///   随系统（黑色模板图，浅色栏显黑、深色栏显白，默认）/
///   白色（固定白，深色状态栏下好看）/
///   彩色（品牌彩色切图，带阴影）。
/// 选择存 UserDefaults（@AppStorage 直连），设置页一改这里立即跟着换。
/// helper 离线时统一降为半透明作区分。
///
/// 2026-11-16 重构·第二轮（用户定案）：S 飘带是**程序主图标，独立一个状态项**
/// —— 监控数字全部搬到 MenuBarMonitors 自建的独立 NSStatusItem 里拼接显示
/// （见 MenuBarMonitors.swift），本视图只渲染 S 飘带本身 + 弹窗/唤窗链路。
struct MenuBarLabel: View {
    // 2026-12-14（性能优化）：只订阅 ConnectionFlag——原来挂整个 MonitorStore，
    // 每拍 5~8 个 @Published 赋值都让本 body 重算（这里只用 connected 一个字段）；
    // S 飘带常驻系统状态栏，重算会牵动 AppKit 状态项布局。
    @ObservedObject private var conn = ConnectionFlag.shared
    @Environment(\.openWindow) private var openWindow
    @AppStorage(UIControlPrefs.K.menubarIcon) private var iconStyle = "auto"

    /// 从 bundle 读 S 飘带切图（构建脚本拷到 Contents/Resources/）
    ///
    /// 2026-11-17（性能自查）：原来每次取图标都 `NSImage(contentsOf:)` 重新解码 PNG。
    /// 菜单栏 label 挂着 `@EnvironmentObject store`，MonitorStore 每拍发 objectWillChange
    /// → body 重算 → 每秒解码一次 PNG。`menuIcon` 是 computed，所以这条链一直在跑。
    /// 现在按「文件名 + 是否模板」缓存，只解码一次。
    private static var iconCache: [String: NSImage] = [:]

    private static func loadIcon(_ name: String, template: Bool) -> NSImage? {
        let key = "\(name)#\(template)"
        if let hit = iconCache[key] { return hit }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = template
        img.size = NSSize(width: 18, height: 18)
        iconCache[key] = img
        return img
    }

    /// 按设置取当前风格的图标；找不到就回退黑色模板，再不行回退系统扇叶符号
    private var menuIcon: NSImage {
        let (name, template): (String, Bool) = {
            switch iconStyle {
            case "white": return ("MenuSIconWhite", false)
            case "color": return ("MenuSIconColor", false)
            default:      return ("MenuSIconTemplate", true)
            }
        }()
        return Self.loadIcon(name, template: template)
            ?? Self.loadIcon("MenuSIconTemplate", template: true)
            ?? NSImage(systemSymbolName: "fanblades.fill",
                       accessibilityDescription: "Sky CC") ?? NSImage()
    }

    var body: some View {
        // 主图标：S 飘带，风格由设置页「状态栏主图标」选择（随系统 / 白 / 彩色）；
        // 后台服务离线时降为半透明作区分。监控数字在右侧独立状态项（MenuBarMonitorBar）。
        Image(nsImage: menuIcon)
            .opacity(conn.connected ? 1 : 0.45)
            .accessibilityLabel(conn.connected ? "Sky CC · 已连接" : "Sky CC · 连接中断")
            // 静默启动时主窗口没被创建，双击 app 图标要靠这里把窗口叫出来。
            // 放在菜单栏图标上是因为它常驻实例化，能拿到 openWindow 环境值。
            .onReceive(NotificationCenter.default.publisher(for: .skyCCShowMain)) { _ in
                // 主窗口已经在（双击启动时 SwiftUI 自己建过一个）就只把它叫到前面，
                // 不要再 openWindow —— 那是第二个窗口的老来源
                if AppPolicy.noMainWindow { openWindow(id: "main") }
                AppPolicy.raiseMainWindow()
            }
            // 2.8.4：第二个实例（比如两条登录项各拉起一个）抢锁失败时，
            // 会在这里发一条跨进程通知，把已有实例的窗口叫出来 ——
            // 用户看到的就是「点一下，窗口出来了」，而不是「双开」或「点了没反应」。
            .onReceive(DistributedNotificationCenter.default().publisher(for: .mcShowMainFromOther)) { _ in
                if AppPolicy.noMainWindow { openWindow(id: "main") }
                AppPolicy.raiseMainWindow()
            }
    }
}

/// 菜单栏弹窗里的分段选择器（自绘）。
///
/// 为什么不用 `Picker(.segmented)`：NSSegmentedControl 的宽度是「文字总宽 + 内建边距」，
/// 不同的选项文字长度会得到不同的整体宽度，且 `.frame(maxWidth:)` 拉不动它 ——
/// 菜单栏面板里「散热模式」和「系统功耗设置」两组按钮因此永远对不齐。
/// 自绘版每段 `frame(maxWidth: .infinity)` 等分容器宽度，两组严格同宽同高。
struct MenuSegmented<T: Hashable>: View {
    var options: [(T, String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                let on = opt.0 == selection
                Button {
                    selection = opt.0
                } label: {
                    Text(opt.1)
                        .font(.system(size: 11.5, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.white : Theme.dim)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(on ? AnyShapeStyle(SkyCCMTheme.accentGradient) : AnyShapeStyle(Color.clear))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .strokeBorder(Color.white.opacity(on ? 0.24 : 0), lineWidth: 0.7)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7)
        )
    }
}

// MARK: - 菜单栏弹出面板（.window 风格）
// 2026-10-19 v2.4.2 按用户要求重整：删掉 CPU温度/显卡温度/散热三格与亮度滑块，
// 只保留两类——「散热模式」（补上「手动」档，手动时带 L0-L7 滑条）和
// 「系统功耗设置」（原「整机性能档」，三档按钮；2.7.10 按原厂 Windows 术语改名）。
struct MenuBarView: View {
    @EnvironmentObject var backend: BackendService
    @Environment(MonitorStore.self) var store
    @Environment(\.openWindow) private var openWindow

    // 2.7.10：与原厂术语对齐 —— 散热模式 1 性能 / 2 标准 / 3 安静，基准模式独立开关
    @State private var thermal: String = "2"
    @State private var benchmark = false
    @State private var perfIndex: Int = 0x11          // 0x11 / 0x22 / 0x33

    // 显卡路由（2026-11-07 用户要求加进弹窗）
    @State private var gpuOn = false
    @State private var gpuBusy = false
    @State private var gpuUnavailable = false
    // 开机默认混合输出（菜单里只提供「关闭 / 准独显直连」两档；重启后生效）
    @State private var hybridBootLevel = 0
    @State private var hybridBusy = false

    @ObservedObject private var conn = ConnectionFlag.shared

    /// 弹窗顶栏的 S 飘带图标（白底版，从 bundle 读一次并缓存）
    private static let headerIcon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuSIconWhite", withExtension: "png"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.size = NSSize(width: 18, height: 18)
        return img
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header

            if PlatformSupport.isUnsupported {
                PlatformUnsupportedOverlay(compact: true)
            } else {
            // 散热模式（= 原厂「散热设置」：0x7AB 低半字节 1/2/3）
            popupCard(title: "散热模式", icon: "bell.fill", tint: Theme.blue, trailing: {
                if benchmark {
                    Text("基准中")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.amber)
                        .padding(.horizontal, 6)
                        .frame(height: 16)
                        .background(Capsule().fill(Theme.amber.opacity(0.16)))
                }
            }) {
                MenuSegmented(options: [("1", "性能"), ("2", "标准"), ("3", "安静")],
                              selection: thermalBinding)
                    .disabled(benchmark)
                    .opacity(benchmark ? 0.5 : 1)
            }

            // 系统功耗设置（= 原厂同名卡片：0x7AB 高半字节 0x11/0x22/0x33）
            popupCard(title: "系统功耗设置", icon: "bolt.fill", tint: Theme.amber) {
                MenuSegmented(options: [(0x11, "高性能"), (0x22, "平衡"), (0x33, "节能")],
                              selection: perfBinding)
                    .disabled(benchmark)
                    .opacity(benchmark ? 0.5 : 1)
            }

            // 混合输出（菜单栏只保留「关闭 / 准独显直连」两档，写入 OpenCore 启动配置）
            popupCard(title: "混合输出", icon: "rectangle.on.rectangle", tint: Theme.purple, trailing: {
                Text("重启后生效")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.amber)
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .background(Capsule().fill(Theme.amber.opacity(0.16)))
            }) {
                MenuSegmented(options: [(0, "关闭"), (4, "准独显直连")],
                              selection: hybridBinding)
                    .disabled(hybridBusy)
                    .opacity(hybridBusy ? 0.5 : 1)
            }
            }

            // 快捷设置（用户定案：这不是「显卡」分类，不设标题行；
            // 启用显卡路由、基准模式、音频增强三行同构，图标 + 标题 + 开关）
            VStack(spacing: 0) {
                if PlatformSupport.isSupported {
                    quickRow(icon: "memorychip", tint: Theme.blue, title: "启用显卡路由",
                             isOn: gpuBinding,
                             disabled: gpuBusy || gpuUnavailable || hybridBootLevel > 0)
                        .help(gpuStatusText)
                    if gpuBusy || gpuUnavailable || hybridBootLevel > 0 {
                        Text(gpuStatusText)
                            .font(.system(size: 10))
                            .foregroundStyle(gpuUnavailable ? Theme.red : Theme.dim2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 3)
                    }
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                        .padding(.vertical, 7)
                    quickRow(icon: "fanblades.fill", tint: Theme.amber, title: "基准模式",
                             isOn: benchmarkBinding)
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                        .padding(.vertical, 7)
                }
                MenuBarAudioSection()
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7)
            )
        }
        .padding(14)
        .frame(width: 296)
        .background(VisualEffectBackground())
        .onAppear {
            syncFromBackend()
            AudioEnhanceModel.shared.refresh()
            if PlatformSupport.isSupported { Task { await refreshGpu() } }
            // 2.7.1：MenuBarExtra 的 .window 面板同样依赖 app 处于 active 才会在
            // 点外部时收起；LSUIElement 常驻后台时不会自动激活，这里显式激活一次。
            NSApplication.shared.activate()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            syncFromBackend()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .skyCCStateChanged)) { _ in
            syncFromBackend()
        }
    }

    // MARK: 弹窗顶栏（v6：渐变 S 图标 + 标题 + 连接胶囊 + 两个圆形图标按钮）

    private var header: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(SkyCCMTheme.accentGradient)
                if let img = Self.headerIcon {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 17, height: 17)
                } else {
                    Image(systemName: "fanblades.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 28, height: 28)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))

            Text("Sky CC")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(Theme.txt)

            HStack(spacing: 4) {
                Circle()
                    .fill(conn.connected ? Theme.green : Theme.red)
                    .frame(width: 5, height: 5)
                Text(conn.connected ? "已连接" : "连接中断")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(conn.connected ? Theme.green : Theme.red)
            }
            .padding(.horizontal, 7)
            .frame(height: 19)
            .background(Capsule().fill((conn.connected ? Theme.green : Theme.red).opacity(0.14)))
            .overlay(Capsule().strokeBorder((conn.connected ? Theme.green : Theme.red).opacity(0.20), lineWidth: 0.7))

            Spacer(minLength: 4)

            roundIconButton(symbol: "macwindow", help: "打开控制台", prominent: true) {
                // 2026-11-16：不再用 noMainWindow 拦 —— Window 场景是单例，
                // 已存在时 openWindow 只把它叫到前面，永远安全。
                openWindow(id: "main")
                AppPolicy.raiseMainWindow()
            }
            roundIconButton(symbol: "power", help: "退出控制台", prominent: false) {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private func roundIconButton(symbol: String, help: String, prominent: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(prominent ? AnyShapeStyle(SkyCCMTheme.accentGradient)
                                    : AnyShapeStyle(Color.primary.opacity(0.06)))
                Circle()
                    .strokeBorder(prominent ? Color.white.opacity(0.28) : Color.primary.opacity(0.18),
                                  lineWidth: 0.8)
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(prominent ? Color.white : Theme.dim)
            }
            .frame(width: 27, height: 27)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(help))
    }

    // MARK: 弹窗卡片

    private func popupCard<Content: View, Trailing: View>(
        title: String, icon: String, tint: Color,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tint.opacity(0.18))
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 20, height: 20)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.txt)
                Spacer(minLength: 4)
                trailing()
            }
            content()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7)
        )
    }

    private func popupCard<Content: View>(
        title: String, icon: String, tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        popupCard(title: title, icon: icon, tint: tint, trailing: { EmptyView() }, content: content)
    }

    private func quickRow(icon: String, tint: Color, title: String,
                          isOn: Binding<Bool>, disabled: Bool = false) -> some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(tint.opacity(0.18))
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 19, height: 19)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.txt)
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .toggleStyle(SkyMSLookSwitchStyle())
                .controlSize(.mini)
                .labelsHidden()
                .disabled(disabled)
        }
        .frame(height: 24)
        .opacity(disabled ? 0.55 : 1)
    }

    private var gpuBinding: Binding<Bool> {
        Binding(get: { gpuOn }, set: { setGpuMode($0) })
    }

    /// 菜单栏混合输出两档：4 = 准独显直连（拷贝引擎），其余一律按关闭显示；
    /// 切换会写入 OpenCore 启动配置（nmhybrid=4 或移除该项），重启后生效。
    private var hybridBinding: Binding<Int> {
        Binding(
            get: { hybridBootLevel == 4 ? 4 : 0 },
            set: { applyHybrid($0) }
        )
    }

    /// 系统功耗档（0x7AB 高半字节）。与散热模式同一套「软件记忆优先」逻辑：
    /// 只有用户点选才写记忆 + 下发，程序回读直接赋 @State 不经过 setter。
    private var perfBinding: Binding<Int> {
        Binding(
            get: { UIControlPrefs.int(UIControlPrefs.K.perfIndex) ?? perfIndex },
            set: { code in
                perfIndex = code
                UIControlPrefs.set(UIControlPrefs.K.perfIndex, code)
                Task { await applyPerf(code) }
            }
        )
    }

    // MARK: - 显卡路由（菜单栏弹窗内的精简版）

    private var gpuStatusText: String {
        if gpuUnavailable { return "缺少显卡路由组件，需重装 app" }
        if hybridBootLevel > 0 { return "混合输出已启用（L\(hybridBootLevel)），无需显卡路由" }
        if gpuBusy { return "正在应用…" }
        return gpuOn ? "已开启：白名单内 app 的 Metal / 视频编解码走独显，名单在控制页"
                     : "已关闭：不注入任何进程，跟随系统"
    }

    private func refreshGpu() async {
        if let d = try? await backend.getJSON("/api/gpu") as? [String: Any] {
            gpuUnavailable = (d["dylibPresent"] as? Bool) == false
            gpuOn = (d["injected"] as? Bool) ?? false
        }
        if let d = try? await backend.getJSON("/api/driver") as? [String: Any],
           let boot = d["boot"] as? [String: Any],
           let flags = boot["flags"] as? [String: Any] {
            hybridBootLevel = (flags["hybrid_level"] as? Int) ?? 0
        }
    }

    private func setGpuMode(_ on: Bool) {
        gpuBusy = true
        gpuOn = on                       // 乐观更新，回读再校正
        Task {
            let r = await backend.post("/api/gpu/mode", ["mode": on ? "dgpu" : "off"])
            gpuBusy = false
            if r["ok"] as? Bool != true { gpuOn = !on }
            await refreshGpu()
        }
    }

    private func applyHybrid(_ level: Int) {
        guard !hybridBusy else { return }
        hybridBusy = true
        let target = level == 4 ? 4 : 0
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DriverFeatureAdmin.setBootKV(key: "nmhybrid",
                                                 value: target == 4 ? "4" : nil)
            DispatchQueue.main.async {
                hybridBusy = false
                if r.ok {
                    hybridBootLevel = target
                    Task { await refreshGpu() }
                }
            }
        }
    }

    /// 当前散热档（0x7AB 低半字节）。乐观更新窗口内以本地选择为准。
    ///
    /// 2.8.8：EC 只在启动时读一次，之后统一取软件记忆（UIControlPrefs），
    /// 与主窗口控制页共用同一份，两个界面不会互相打架。
    private var currentThermal: String {
        if let t = UIControlPrefs.string(UIControlPrefs.K.thermal) { return t }
        return thermal
    }

    private var thermalBinding: Binding<String> {
        Binding(
            get: { currentThermal },
            set: { newValue in
                thermal = newValue
                UIControlPrefs.set(UIControlPrefs.K.thermal, newValue)
                Task { await applyThermal(Int(newValue) ?? 2) }
            }
        )
    }

    /// 基准模式（文档 §3.3）。软件记忆优先。
    private var benchmarkBinding: Binding<Bool> {
        Binding(
            get: { UIControlPrefs.bool(UIControlPrefs.K.benchmark) ?? benchmark },
            set: { v in
                benchmark = v
                UIControlPrefs.set(UIControlPrefs.K.benchmark, v)
                Task { await applyBenchmark(v) }
            }
        )
    }

    private func syncFromBackend() {
        guard PlatformSupport.isSupported else { return }
        // EC 只在启动时读一次 → 播种软件记忆；之后一律读记忆
        UIControlPrefs.seedIfNeeded(store.fan)
        if let t = UIControlPrefs.string(UIControlPrefs.K.thermal) { thermal = t }
        if let mi = UIControlPrefs.int(UIControlPrefs.K.perfIndex), [0x11, 0x22, 0x33].contains(mi) {
            perfIndex = mi
        }
        if let b = UIControlPrefs.bool(UIControlPrefs.K.benchmark) { benchmark = b }
    }

    private func applyThermal(_ level: Int) async {
        _ = await backend.post("/api/fan", ["thermal": level])
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    private func applyBenchmark(_ on: Bool) async {
        _ = await backend.post("/api/fan", ["benchmark": on])
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }

    private func applyPerf(_ code: Int) async {
        _ = await backend.post("/api/fan", ["modeindex": code])
        NotificationCenter.default.post(name: .skyCCStateChanged, object: nil)
    }
}

/// 菜单栏快捷卡里的音频增强区：单独观察 AudioEnhanceModel，
/// 拖动音效滑块时只重算这一小块，不再带动整个菜单栏弹窗重排。
private struct MenuBarAudioSection: View {
    @ObservedObject private var audio = AudioEnhanceModel.shared

    // 音频增强打开后，快捷卡内联展开「音效调优 / 均衡器」选项
    @State private var audioExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            audioRow
            if let warning = audio.signalWarning {
                Text(warning)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Theme.amber.opacity(0.10))
                    )
                    .padding(.top, 5)
            }
            if audio.isOn && audioExpanded {
                MenuBarAudioOptions(model: audio)
                    .padding(.top, 7)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .onChange(of: audio.isOn) { _, on in
            if on {
                withAnimation(.easeOut(duration: 0.16)) { audioExpanded = true }
            }
        }
    }

    private var audioBinding: Binding<Bool> {
        Binding(get: { audio.isOn }, set: { audio.setEnabled($0) })
    }

    /// 音频增强行：开关打开后标题右侧出现箭头，点击整行（开关除外）收起/展开；关闭后不显示箭头与下拉。
    private var audioRow: some View {
        let disabled = !audio.available || audio.routeBlocked || audio.isBusy
        return HStack(spacing: 8) {
            // 点击区只包左侧内容（含空白），把开关排除在外，避免点开关时顺带收起/展开
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(Theme.purple.opacity(0.18))
                    Image(systemName: "waveform")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.purple)
                }
                .frame(width: 19, height: 19)
                Text("音频增强")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.txt)
                if audio.isOn {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.dim)
                        .rotationEffect(.degrees(audioExpanded ? 0 : -90))
                        .frame(width: 16, height: 24)
                        .padding(.leading, -4)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                guard audio.isOn else { return }
                withAnimation(.easeOut(duration: 0.15)) { audioExpanded.toggle() }
            }

            Toggle("", isOn: audioBinding)
                .toggleStyle(SkyMSLookSwitchStyle())
                .controlSize(.mini)
                .labelsHidden()
                .disabled(disabled)
        }
        .frame(height: 24)
        .opacity(disabled ? 0.55 : 1)
        .help(audioHelpText)
    }

    private var audioHelpText: String {
        if !audio.available { return "需要 macOS 14.2 及以上" }
        if audio.routeBlocked { return "当前为耳机 / 外接输出，请切换到内建扬声器" }
        return audio.isOn ? "音频增强已开启" : "音频增强已关闭"
    }
}

// MARK: - macOS 材质背景
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - 根视图：侧边栏 + 详情
//
// 2.7.0 重排：原来六个平铺页（仪表盘/监控/全部信息/控制/键盘灯效/系统）语义混乱——
// 「仪表盘」与「监控」有一半重叠，「控制」里塞了散热/充电/亮度/音量/休眠五类东西。
// 现在按「看」与「改」两分：
//   监测 · 性能（每核 / 内存分项 / 双显卡 / 每卷 / SMART / 风扇 / 电池）
//   监测 · 概览（机型 hero + 身份卡 + 存储）
//   硬件 · 控制（散热模式、手动风扇/温控曲线、充电阈值——全部写 EC）
//   硬件 · 灯效（键盘 RGB、逐键投影、海岸灯）
//   硬件 · NVIDIA 驱动（版本对照、组件、一键安装/卸载）
//   系统 · 全部信息（原生采集的每个字段，排查用）
//   系统 · 设置（外观、菜单栏图标、版本、系统调整）
// 3.0.3.7：「概览」页删除（用户要求）——6 个 KPI 有 5 个与性能页重复，hero 挪到性能页
// 顶部，设备/本机/系统三张身份卡挪到设置页（见 SystemIdentity.swift）。
/// 通过 AppKit 直接约束主窗口的最小尺寸。
///
/// 之前用 `.frame(minWidth: 852, minHeight: 552)` 包住 `RootView`（或直接加在
/// `NavigationSplitView` 上）时，SwiftUI 的窗口级最小尺寸约束会干扰
/// `NavigationSplitView` 的原生侧栏展开动画：侧栏展开过程中详情列保持展开前的
/// 旧宽度并被整块向右推，右侧溢出窗口，直到动画结束才缩回正常宽度。
/// 改成在 AppKit 层约束后，窗口最小尺寸限制保持有效，同时分栏动画正常。
///
/// 只写 `NSWindow.minSize` 还不够：SwiftUI 会在后续布局里把它重置掉（表现为窗口
/// 又能拖到更小、布局约束异常甚至崩溃）。这里再加两道保险：
/// 1. 代理 `NSWindowDelegate.windowWillResize`，用户拖拽时直接卡住最小尺寸；
/// 2. 监听 `NSWindow.didResizeNotification`，恢复/程序化改小时立即夹回。
///
/// 另外最小高度要补上标题栏占高（fullSizeContentView 下为 52pt）：以前
/// `.frame(minHeight: 552)` 实际得到的最小整窗高度是 552 + 标题栏高度。
private struct WindowMinContentSizeSetter: NSViewRepresentable {
    let minSize: NSSize

    func makeNSView(context: Context) -> WindowMinContentSizeView {
        let view = WindowMinContentSizeView()
        view.minSize = minSize
        return view
    }

    func updateNSView(_ nsView: WindowMinContentSizeView, context: Context) {
        nsView.minSize = minSize
        nsView.scheduleApply()
    }
}

private final class WindowMinContentSizeView: NSView {
    var minSize: NSSize = .zero
    private var proxy: WindowMinSizeDelegateProxy?
    private var resizeObserver: NSObjectProtocol?
    private weak var observedWindow: NSWindow?
    private var titlebarHeight: CGFloat = 0
    private var isClamping = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attach(to: window)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            detach()
        }
    }

    deinit {
        detach()
    }

    private func detach() {
        if let token = resizeObserver {
            NotificationCenter.default.removeObserver(token)
            resizeObserver = nil
        }
        if let window = observedWindow, let proxy = proxy, window.delegate === proxy {
            window.delegate = proxy.target
        }
        observedWindow = nil
    }

    private func attach(to window: NSWindow?) {
        if let token = resizeObserver {
            NotificationCenter.default.removeObserver(token)
            resizeObserver = nil
        }
        observedWindow = window
        guard let window = window else { return }
        installProxy(on: window)
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            guard let self = self, let window = window else { return }
            self.apply(to: window)
        }
        apply(to: window)
        scheduleApply()
    }

    func scheduleApply() {
        DispatchQueue.main.async { [weak self] in self?.applyToCurrentWindow() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.applyToCurrentWindow()
        }
    }

    private func applyToCurrentWindow() {
        guard let window = window else { return }
        installProxy(on: window)
        apply(to: window)
    }

    private func installProxy(on window: NSWindow) {
        if proxy == nil { proxy = WindowMinSizeDelegateProxy() }
        guard let proxy = proxy else { return }
        if window.delegate !== proxy {
            proxy.target = window.delegate
            window.delegate = proxy
        }
    }

    private func apply(to window: NSWindow) {
        guard minSize.width > 0, minSize.height > 0 else { return }
        installProxy(on: window)
        let measuredTitlebar = window.frame.height - window.contentLayoutRect.height
        if measuredTitlebar > 0 {
            titlebarHeight = measuredTitlebar
        }
        let target = NSSize(width: minSize.width, height: minSize.height + titlebarHeight)
        if window.minSize != target {
            window.minSize = target
        }
        proxy?.minFrameSize = target
        if window.frame.width < target.width - 0.5 || window.frame.height < target.height - 0.5 {
            guard !isClamping else { return }
            isClamping = true
            defer { isClamping = false }
            var frame = window.frame
            frame.size.width = max(frame.size.width, target.width)
            frame.size.height = max(frame.size.height, target.height)
            if let screen = window.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                if frame.maxX > visible.maxX {
                    frame.origin.x = max(visible.minX, visible.maxX - frame.width)
                }
                if frame.maxY > visible.maxY {
                    frame.origin.y = max(visible.minY, visible.maxY - frame.height)
                }
            }
            window.setFrame(frame, display: true)
        }
    }
}

/// 转发原窗口 delegate 的同时，在拖拽改尺寸时卡住最小尺寸。
private final class WindowMinSizeDelegateProxy: NSObject, NSWindowDelegate {
    weak var target: NSWindowDelegate?
    var minFrameSize: NSSize = .zero

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return target?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if super.responds(to: aSelector) { return nil }
        return target
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        var size = frameSize
        clamp(&size)
        if let target = target, let adjusted = target.windowWillResize?(sender, to: size) {
            size = adjusted
            clamp(&size)
        }
        return size
    }

    private func clamp(_ size: inout NSSize) {
        if minFrameSize.width > 0 { size.width = max(size.width, minFrameSize.width) }
        if minFrameSize.height > 0 { size.height = max(size.height, minFrameSize.height) }
    }
}

struct RootView: View {
    enum Page: String, CaseIterable, Identifiable {
        // 2026-12-11（用户要求）：新增「体检中心」——NativeVT / NVDEC / CUDA 三线体检，
        // 排在性能监测后（方案 docs/体检中心方案.md）
        // 2026-12-11（用户要求）：NVIDIA 驱动 + 网卡驱动 两页合并为「驱动组件」；
        // 两页的驱动组件状态卡移入体检中心（见 HealthCheckView）
        case overview, performance, health, menubar, control, lighting, drivers, nvdriver, alldata, settings
        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "设备概览"
            // 2026-11-17（用户要求）：侧边栏项由「设备监测」改为「性能监测」
            case .performance: return "性能监测"
            case .health: return "体检中心"
            case .menubar: return "状态栏"
            case .control: return "设备控制"
            case .lighting: return "灯光矩阵"
            case .drivers: return "驱动组件"
            case .nvdriver: return "NVIDIA设置"
            case .alldata: return "全部信息"
            case .settings: return "设置"
            }
        }
        var subtitle: String {
            switch self {
            case .overview: return "设备 · 存储"
            case .performance: return "CPU · GPU · 内存 · 网络 · 风扇 · 电池"
            case .health: return "硬解硬编 / CUDA / 无线 / 驱动组件"
            case .menubar: return "监控项逐项开关 · 按盘显示"
            case .control: return "散热 / 功耗 / 风扇手动 / 充电"
            case .lighting: return "键盘 RGB / 逐键投影 / 海岸灯"
            case .drivers: return "NVIDIA / 网卡 · 一键安装更新"
            case .nvdriver: return "实时显示 · TGP · 混合输出 / 启动配置 · HEVC 4:4:4"
            case .alldata: return "原生采集的每个字段"
            case .settings: return "外观 / 菜单栏 / 系统控制"
            }
        }
        var icon: String {
            switch self {
            case .overview: return "gauge"
            case .performance: return "waveform.path.ecg"
            case .health: return "stethoscope"
            case .menubar: return "menubar.dock.rectangle"
            case .control: return "slider.horizontal.3"
            case .lighting: return "keyboard"
            case .drivers: return "wrench.and.screwdriver"
            case .nvdriver: return "display"
            case .alldata: return "list.bullet.rectangle"
            case .settings: return "gearshape"
            }
        }
        var tint: Color {
            switch self {
            case .overview: return Theme.blue
            case .performance: return Theme.cyan
            case .health: return Theme.purple
            case .menubar: return Theme.blue
            case .control: return Theme.amber
            case .lighting: return Theme.purple
            case .drivers: return Theme.green
            case .nvdriver: return Theme.blue
            case .alldata: return Theme.green
            case .settings: return Theme.dim
            }
        }
        /// 侧边栏分组标题
        var group: String {
            switch self {
            case .overview, .performance, .health, .menubar: return "监测"
            case .control, .lighting: return "硬件"
            case .drivers, .nvdriver: return "驱动"
            case .alldata, .settings: return "系统"
            }
        }
        static let groups = ["监测", "硬件", "驱动", "系统"]
        /// 侧边栏可见项。`alldata`（全部信息）按用户要求隐藏——原生字段表是排障用的，
        /// 留在代码里（case 与 AllDataView 都还在），需要时把这里过滤去掉即可恢复。
        static func inGroup(_ g: String) -> [Page] {
            allCases.filter {
                $0.group == g && $0 != .alldata
                    && !($0 == .nvdriver && PlatformSupport.isX15Arc)
            }
        }
    }

    @State private var page: Page = .overview
    /// 原生侧栏列可见性；窗口低于 1020 时自动切到 .detailOnly，拉宽超过 1020 自动展开。
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// 原生侧栏已隐藏 -> 详情区左侧显示 64pt 伪侧栏。
    @State private var nativeSidebarHidden = false
    /// 上一次窗口宽度（0 = 还没收到首帧）。
    @State private var lastWindowWidth: CGFloat = 0
    /// 本次收起是否由窗口变窄自动触发；只有自动收起才在拉宽后自动展开，
    /// 用户手动收起/展开不会跟窗口宽度抢状态。
    @State private var autoCollapsed = false
    init() {
        if let p = Page(rawValue: UIPreview.initialPageRaw) {
            _page = State(initialValue: p)
            _detailPage = State(initialValue: p)
        }
    }
    // 2026-12-14（用户反馈）：浅色下从一行切到另一行，旧选中行的白字要「卡一下」
    // 才翻回黑 —— 根因是点行后 page 一变，**同一个 SwiftUI 事务**里既翻侧边栏
    // 文字、又整页换装（新详情页构建 + 整窗 AutoLayout 重排）；macOS 所有视觉
    // 更新要在同一笔 CATransaction 提交里落地，详情页那层重排拖慢整个提交，
    // 旧选中行的反色就被压到提交落地才翻。深色主题没有黑白反转所以看不出。
    //
    // 修法 = 拆两笔事务：`page` 只管侧边栏锚点（高亮/文字立即翻），
    // `detailPage` 是详情页锚点，onChange 里 **推迟到下一个 runloop 拍**再跟上
    //（async 落在独立事务里，不跟侧边栏那笔提交挤在一起）。中间这拍（~16ms）
    // 详情页还挂着旧页，肉眼不可见。
    @State private var detailPage: Page = .overview
    // 最小宽度：整窗最小 = 852 = 期望主页面内容宽 788 + 收起态 64pt 伪侧栏。
    // 低于 1020 自动收起（展开态 1020 − 侧边栏 232 = 详情列 788），拉宽超过 1020
    // 自动展开；这样无论窗口缩到最小还是展开态，页面可视宽度都不少于 788。
    // 窗口级下限由 AppKit 的 minSize 提供（见 WindowMinContentSizeSetter），
    // 不能用 SwiftUI 的 frame(minWidth:) 包住 NavigationSplitView。
    @EnvironmentObject private var backend: BackendService
    // 2026-11-17（性能自查）：**不要**在这里持有 MonitorStore。
    // @EnvironmentObject / @ObservedObject 是「整对象订阅」——只要 store 发出
    // objectWillChange（每秒至少一次：overview / sensors / history / updatedAt…），
    // RootView 的 body 就整体重算：侧边栏 18 行 List + 详情页 + 整窗 AutoLayout
    // 全部重来。而这里真正用到的只有 `connected` 一个布尔（侧边栏底部状态点）。
    // 现在那个状态点抽成独立的 SidebarFooter（自己订阅 store），RootView 不再
    // 因为监控数据每拍变化而重建骨架。

    // 2026-12-18 切页性能优化（Master 方案）：
    // 旧写法把 `page`/`detailPage` 直接放在 RootView.body 的 onChange 里读：
    // 每次点侧栏先重建一次 root（侧栏 + NavigationSplitView + 旧详情页），
    // 下一拍 detailPage 再重建一次 root（整个 split view + 新详情页）——连续两笔
    // 全量布局让切页明显发卡。现在 RootView.body 不读取这两个 State 的值：
    // 只有 SidebarPanel 读 page、DetailHost 读 detailPage，父级 NavigationSplitView
    // 与背景层不再跟着重算；跨页跳转与侧栏点击统一走 route(to:)，保留
    // 「侧栏先翻色、详情页下一拍换装」的两笔事务策略。
    private func route(to p: Page) {
        guard p != (page) else { return }
        SwitchTrace.begin(p.rawValue)
        // 2026-12-19 性能：原来分两拍（先 page 侧栏翻色、下一拍再 detailPage 换页），
        // 一次点击要跑两轮 SwiftUI 更新 + 两轮布局；现在同一笔事务里一起改，
        // SwiftUI 会合并成一次更新，切页更跟手。
        page = p
        detailPage = p
    }

    private func setSidebarCollapsed(_ collapsed: Bool, automatic: Bool = false) {
        autoCollapsed = collapsed && automatic
        withAnimation(.easeInOut(duration: 0.16)) {
            columnVisibility = collapsed ? .detailOnly : .all
            nativeSidebarHidden = collapsed
        }
    }

    /// 窗口尺寸变化统一处理（对齐 SkyVF）：通过 background 观察，不把
    /// NavigationSplitView 包进 GeometryReader，避免侧栏展开/收起动画期间
    /// 详情列被整块右推再缩回。
    /// 窗口低于 1020 时自动收成 64pt 图标栏；若这次是自动收起，
    /// 拉宽超过 1020 后自动展开回原生侧栏（正好 1020 时保持当前状态，防抖）。
    private func handleWindowSizeChange(_ size: CGSize) {
        let old = lastWindowWidth
        lastWindowWidth = size.width
        if old == 0 {
            if size.width < 1020 && !nativeSidebarHidden {
                setSidebarCollapsed(true, automatic: true)
            }
            return
        }
        if size.width < 1020 && old >= 1020 && !nativeSidebarHidden {
            setSidebarCollapsed(true, automatic: true)
        } else if size.width > 1020 && old <= 1020 && autoCollapsed {
            setSidebarCollapsed(false)
        }
    }

    /// 低于 1020 时用户手动点原生侧栏展开：在侧栏展开的同一笔动画里
    /// 把窗口宽度一起补到 1020，让侧栏宽度、页面让位和窗口宽度同步过渡；
    /// 不要把展开先退回再二次展开，否则会有动画跳变。
    private func expandWindowWithManualSidebarOpen() {
        guard let window = NSApp.windows.first(where: AppPolicy.isMainWindow),
              window.frame.width < 1020 else { return }

        var frame = window.frame
        frame.size.width = 1020
        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            if frame.maxX > visible.maxX {
                frame.origin.x = max(visible.minX, visible.maxX - frame.width)
            }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            window.animator().setFrame(frame, display: true)
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarPanel(selection: $page, onRoute: route)
        } detail: {
            DetailHost(selection: $detailPage, onRoute: { route(to: $0) })
                .environment(\.skyccSidebarCollapsed, nativeSidebarHidden)
            // 整窗最小宽 = 852（收起态 64 伪侧栏 + 788 页面宽），详情列和根视图
            // 都不挂 frame(minWidth:) —— SwiftUI 的最小尺寸约束会干扰侧栏展开动画；
            // 改由 WindowMinContentSizeSetter 在 AppKit 层设置。展开态在 1020 宽度下
            // 详情列正好 788。
            // 2026-11-14（用户要求）：去掉详情列顶部工具条里的小字页名 ——
            // 每页内容区已有 PageHeader 大标题，重复了。窗口标题仍是「Sky CC」。
        }
        // 原生侧栏开关（或自动收起）后同步隐藏态，驱动伪侧栏淡入/淡出。
        .onChange(of: columnVisibility) { newValue in
            let hidden = (newValue == .detailOnly)
            if hidden != nativeSidebarHidden {
                // 用户通过原生侧栏开关手动操作：不再让宽度变化自动展开。
                autoCollapsed = false
                // 窄窗下手动展开：窗口扩到 1020 与侧栏展开同时进行。
                if !hidden && nativeSidebarHidden {
                    expandWindowWithManualSidebarOpen()
                }
                withAnimation(.easeInOut(duration: 0.16)) {
                    nativeSidebarHidden = hidden
                }
            }
        }
        // 用 background 观察窗口尺寸，不改变 NavigationSplitView 的布局结构；
        // 只在跨过 1020 阈值时触发自动收起/展开。
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { handleWindowSizeChange(geo.size) }
                    .onChange(of: geo.size) { _, newSize in
                        handleWindowSizeChange(newSize)
                    }
            }
        )
        // 用 AppKit 设窗口最小内容尺寸，替代 SwiftUI 的 frame(minWidth:minHeight:)。
        .background(WindowMinContentSizeSetter(minSize: NSSize(width: 852, height: 552)))
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("--ui-sidebar-collapsed") {
                setSidebarCollapsed(true)
            }
        }
        // 跨页跳转（控制页「去灯效页」）
        .onReceive(NotificationCenter.default.publisher(for: .mcGotoPage)) { note in
            if let raw = note.object as? String, let p = Page(rawValue: raw) {
                route(to: p)
            }
        }
        // 页头标题栏（2026-12-14 原型终案）：页名/副标题由各页 pageToolbarHeader
        // 的 ToolbarItem(.navigation) 渲染，RootView 不再管窗口标题文字。
        // 2026-11-15 用户定案（第三轮）：公共背景层提到整窗（侧边栏 + 详情共用一张图/一个底色），
        // 各页不再单独铺背景
        .pageBackground()
        .tint(SkyCCMTheme.accent)
        // 2026-11-15（用户要求）：App 自更新 UI 挂根视图 —— 启动期静默检查发现更新时
        // 设置页可能根本没打开，sheet/alert 必须任何页面都能弹（拆进独立 ViewModifier，
        // 避免 body 太大触发编译器 type-check 超时）
        .modifier(RootUpdateOverlays())
        // 尝鲜体验：远程公告解锁 + 持久尝鲜弹窗 + 应用内下载完成提示，同样挂根视图
        .modifier(TrialCenterRootOverlay())
    }

    /// App 自更新 UI（sheet + 两个 alert + 启动静默检查），挂根视图的 modifier。
    /// 拆出独立类型（2026-11-15）：body 里全写在一起编译器 type-check 超时。
    /// @ObservedObject 持有单例：@Published 状态变化时这里重算，sheet/alert 才会弹出来。
    private struct RootUpdateOverlays: ViewModifier {
        @ObservedObject private var updater = AppUpdater.shared
        func body(content: Content) -> some View {
            content
                // sheet：手动检查的转圈 / 下载进度 / 安装进度（AppUpdateSheet）
                .sheet(isPresented: Binding(
                    get: { updater.sheetVisible },
                    set: { if !$0 { updater.sheetDismissed() } })) {
                    AppUpdateSheet()
                }
                // 静默/手动检查发现新版本 → 确认框（更新 / 取消）
                .alert("发现新版本", isPresented: Binding(
                    get: { updater.showUpdateAlert },
                    set: { updater.showUpdateAlert = $0 }),
                    presenting: updater.updateInfo) { info in
                    Button("更新") { updater.startUpdate() }
                    Button("取消", role: .cancel) {}
                } message: { info in
                    // 文案在 AppUpdater.updateConfirmMessage 生成（ViewBuilder 里写复杂插值会超时）
                    Text(AppUpdater.updateConfirmMessage(info))
                }
                // 安装完成 → 重启确认
                .alert("更新完成", isPresented: Binding(
                    get: { updater.showRelaunchAlert },
                    set: { updater.showRelaunchAlert = $0 })) {
                    Button("重启 Sky CC") { updater.relaunchApp() }
                    Button("稍后", role: .cancel) {}
                } message: {
                    Text("新版本已安装完成，重启 Sky CC 后生效。")
                }
                // 全局更新调度：启动后先按缓存摆正侧边栏徽标，之后每 6 小时自动检查一次
                // 全部更新（驱动组件清单 / 全部卡片 / SkyCC 自身 / 尝鲜体验），后台运行也生效。
                // 手动刷新缓存窗口 60 秒，统一由 UpdateCadence 控制。
                .task {
                    if UIPreview.isActive { return }
                    UpdateScheduler.shared.start()
                    // 连续互通注入无持久性（LaunchAgent 覆盖副本不在自动加载路径，
                    // 重启归零，用户拍板）：App 启动不做 reArm，要开就在控制页再点
                }
        }
    }

}

// MARK: - 切页子视图（隔离状态读取，避免 RootView 整棵重算）

/// 侧边栏容器：只读取 `selection`（page），点击后经 `onRoute` 更新路由。
/// 背景/玻璃/系统壳清理等修饰器仍挂在这一层，RootView 不再因切页重算。
private struct SidebarPanel: View {
    @Binding var selection: RootView.Page
    let onRoute: (RootView.Page) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 2026-12-14（26 上探实装修正）：logo 挪出 List——26 的 inset grouped
            // List 会给 section 卡片自带顶部内边距，logo 卡片顶不进窗口顶，红绿灯
            // 上方空一条带（实装截图 vs C35 原型对照）。挪出来直接铺在玻璃上，
            // 和原型首行同位置；<26 无卡片化，观感基本不变。
            appHeaderRow
                .padding(.horizontal, 28)
            navList
        }
        // 2026-11-18（探针 A/B 对照 + 用户定案）：不再用 .listStyle(.sidebar)——
        // 用户更喜欢单独 List 的观感（选中态是普通高亮，不带 sidebar 样式的
        // 系统材质语义）；背景透明度由下面这组 modifier 控制。
        .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 270)
        // 2026-12-14：26 上页头已改 safeAreaBar 自绘、窗口没有 NSToolbar，不存在
        // 要移除的侧边栏折叠按钮；toolbar(removing:) 反而可能凭空实例化出空
        // toolbar 产生 toolbar 安全区——只在 <26 保留。
        .legacySidebarToggleRemoval()
        // 2026-12-16 定稿（C39 原型）：玻璃皮肤开 + 26 = 整列 Liquid Glass 板
        // （压在公共背景层上，玻璃感来自对身后内容的系统模糊）。
        // 2026-12-16 共存定稿（图留底座）：玻璃板必须挂在 sidebarBackground()
        // **之前**——修饰器越靠后越靠外（垫越底），层叠=专属图(最底)→玻璃→内容，
        // 玻璃糊的就是那张图；旧顺序图先挂会把玻璃整个盖住，玻璃白挂。
        .sidebarGlassPanel()
        // 2026-11-15 用户定案（第三轮）：侧边栏**透到公共背景层**，不再有独立背景层 ——
        // 公共背景（皮肤预设色 / 背景图）在根视图整窗铺一次（见 body 最外层 .pageBackground()）；
        // 选了侧边栏专属图时 sidebarBackground() 铺那张图遮住公共层，没选就直达公共层。
        // 2026-12-14：挂 VStack 上（logo 挪出 List 后，专属图要盖住整列含 logo 区）。
        .sidebarBackground()
        // 2026-12-18：清掉 macOS 26 系统自动附加的侧栏玻璃/背板，透出底部背景。
        .sidebarClearSystemChrome()
        // 2026-12-14 定稿（C35 原型）：macOS 26 上侧边栏上探进标题栏区域——
        // 红绿灯落在侧边栏里（原生 Finder 同形态）。<26 有系统真标题栏占位，不需要。
        .sidebarTopExtend()
    }

    /// 侧边栏导航列表（SkyMS 标准：毛玻璃 + 自定义分组按钮 + 渐变图标选中态）
    private var navList: some View {
        // 底部连接状态用 VStack 真正占位，不能再用 safeAreaInset 覆盖在滚动列表上：
        // 窗口压到最小高度时列表开始滚动，透明底的 Footer 会让后面的导航项从底部
        // 透出来（截屏：核心服务下方还露出被裁掉的「灯光矩阵」一行）。
        VStack(spacing: 0) {
            PageScrollView(compensateScrollbar: false) {
                VStack(spacing: 2) {
                    ForEach(RootView.Page.groups, id: \.self) { g in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(g)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 14)
                                .padding(.bottom, 4)
                            ForEach(RootView.Page.inGroup(g)) { p in
                                navRow(p)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }

            // 侧边栏左下角：连接状态 + 退出控制台（独立视图，只订阅连接状态）
            SidebarFooter()
        }
    }

    /// 侧边栏一项（SkyMS 标准：26×26 渐变图标块 + 单行标题 + 选中渐变胶囊底）
    private func navRow(_ p: RootView.Page) -> some View {
        let selected = p == selection
        return Button {
            onRoute(p)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? AnyShapeStyle(SkyCCMTheme.tileGradient) : AnyShapeStyle(Color.primary.opacity(0.055)))
                    Image(systemName: p.icon)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(selected ? Color.white : Color.secondary)
                }
                .frame(width: 26, height: 26)
                .shadow(color: selected ? SkyCCMTheme.accent.opacity(0.30) : .clear, radius: 5, x: 0, y: 2)
                .accessibilityHidden(true)

                Text(p.title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.82))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let kind = UpdateBadgeKind(p) {
                    SidebarUpdateBadge(kind: kind, selected: selected)
                }
                if p == .drivers {
                    DriverBusyDot(kinds: [.nvidia, .network, .userland, .llama, .pytorch])
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
                    .animation(.easeInOut(duration: 0.12), value: selected)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.24) : Color.clear, lineWidth: 0.7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(p.subtitle)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(p.title))
        .accessibilityHint(Text(p.subtitle))
        .accessibilityAddTraits(selected ? .isSelected : [])
        // 2026-12-19 性能：原来 .animation 挂在整行上，选中态变化会把整行（含
        // 文字字重、图标、阴影）都拉进动画事务；现在只让选中胶囊底色做淡入淡出。
    }

    /// 侧边栏顶部：横版 lockup（2026-11-18 定稿：再放大 + 去掉版本号）
    private var appHeaderRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let logo = Self.cachedLogoHorizontal {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(height: 56)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // 2026-12-14 实装修正：还原原始节奏（vertical 10 / 无额外顶底间距）——
        // 加呼吸感的尝试被用户否了「感觉怪怪的」。只保留挪出 List + 红绿灯让位。
        .padding(.vertical, 10)
        .padding(.top, Self.sidebarTopClearance)
    }

    /// 26 上侧边栏上探后顶部让位高度。原版（真标题栏+List 分组）logo 顶距窗口顶
    /// 实测 75pt（截图量取：标题栏 28 + List 首段内边距 ~20 + vertical 10 + 段间距）；
    /// logo 挪出 List 后系统内边距消失，让位 = 75 - vertical 10 = 65（2026-12-14）
    private static var sidebarTopClearance: CGFloat {
        if #available(macOS 26.0, *) { return 65 }
        return 0
    }

    /// 横版组合标（构建时拷到 Resources/LogoComboHorizontal.png）
    /// 2026-11-18：改走 BrandAssets 多级减半预缩放（1644px 直接缩 56pt 必出锯齿）
    private static let cachedLogoHorizontal: NSImage? =
        BrandAssets.prescaled("LogoComboHorizontal", targetPixelHeight: 112)
}

/// 详情页宿主：只读取 `detailPage`；切换时只重建这个子树，不带动侧栏/根布局。

/// 切页耗时探针（2026-12-18 性能专项）：仅在 `SKYCC_TRACE_SWITCH=1` 时输出，
/// 平时零开销（enabled 是 let 常量，false 时所有 mark 直接 return）。
/// 关注两段：click→appear（视图树构建）、appear→first-frame（首次布局+绘制）。
enum SwitchTrace {
    static let enabled = ProcessInfo.processInfo.environment["SKYCC_TRACE_SWITCH"] != nil
    private static var start: CFAbsoluteTime = 0
    private static var page = ""

    static func begin(_ name: String) {
        guard enabled else { return }
        start = CFAbsoluteTimeGetCurrent()
        page = name
    }

    static func mark(_ stage: String) {
        guard enabled, start > 0 else { return }
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        let line = String(format: "[switch] %@ → %@ %.1f ms\n", page, stage, ms)
        let url = URL(fileURLWithPath: "/tmp/skycc_switch.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

private struct DetailHost: View {
    @Binding var selection: RootView.Page
    let onRoute: (RootView.Page) -> Void
    @Environment(\.skyccSidebarCollapsed) private var sidebarCollapsed
    @State private var railVisible = false
    @State private var railTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .leading) {
            content
                .id(selection)
                .onAppear {
                    SwitchTrace.mark("appear")
                    DispatchQueue.main.async { SwitchTrace.mark("first-frame") }
                }

            if sidebarCollapsed {
                ZStack(alignment: .leading) {
                    if railVisible {
                        SkyCCPseudoSidebarView(selection: selection, onRoute: onRoute)
                            .padding(.top, SkyCCPseudoSidebarView.topBarClearance)
                            .transition(.opacity)
                    }
                }
                .frame(width: 64)
                .frame(maxHeight: .infinity, alignment: .top)
                .zIndex(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // macOS 26 页头是自绘 safeAreaBar（内容忽略顶部安全区），伪侧栏与页头共用
        // 窗口顶坐标，按 68pt 页头高度下移；<26 内容本就在系统标题栏下方。
        .sidebarTopExtend()
        .onAppear { syncPseudoRail(sidebarCollapsed) }
        .onChange(of: sidebarCollapsed) { collapsed in
            syncPseudoRail(collapsed)
        }
        .onDisappear { railTask?.cancel() }
    }

    /// 原生侧栏收起动画结束后，图标栏再从左侧淡入；收起时立即取消。
    private func syncPseudoRail(_ collapsed: Bool) {
        railTask?.cancel()
        if collapsed {
            railVisible = false
            railTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 260_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    railVisible = true
                }
            }
        } else {
            withAnimation(.easeOut(duration: 0.12)) {
                railVisible = false
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch selection {
        case .overview: OverviewView()
        case .performance: MonitorView()
        case .health: HealthCheckView()
        case .menubar: MenuBarStatusView()
        case .control: ControlView()
        case .lighting: RGBView()
        case .drivers: DriversView()
        case .nvdriver:
            if PlatformSupport.isX15Arc { DriversView() } else { DriverFeaturesView() }
        case .alldata: AllDataView()
        case .settings: MiscView()
        }
    }
}

// MARK: - 侧边栏底部状态条

/// 驱动页在后台忙时，侧边栏那一行右侧的小转圈。
///
/// 2026-11-22（用户报 bug）：安装/下载中人切到别的页面，看不出还在跑，
/// 以为断掉了。这里只订阅 DriverInstallCenter 一个单例 —— 和 SidebarFooter 同理，
/// 把重新计算的范围收敛到这个小视图，不带着整个 List 一起重算。
private struct DriverBusyDot: View {
    /// 2026-12-11：驱动页合并后一行可能对应多个安装位，任一忙就转
    let kinds: [DriverInstallCenter.Kind]
    @ObservedObject private var center = DriverInstallCenter.shared

    var body: some View {
        Group {
            if let slot = kinds.first(where: { center.slot($0).phase.isBusy }) {
                ProgressView()
                    .controlSize(.mini)
                    .help(center.slot(slot).phase.label)
            }
        }
    }
}

/// 侧边栏左下角：后台服务状态 + 退出按钮。
///
/// 2026-11-17（性能自查）从 RootView 抽出来独立成视图：
/// 它只需要 `MonitorStore.connected` 一个字段，如果让它跟着 RootView 一起订阅
/// 整个 store，监控数据每拍（1~5 秒）都会把侧边栏 List、详情页、整窗约束求解
/// 全部重算一遍 —— 采样里那条 `updateConstraintsIfNeeded → NSISEngine` 热点
/// 就是这么来的。现在重算范围收敛到这一行 HStack。
/// 2026-12-14：改订阅 ConnectionFlag——原来 @ObservedObject store 仍会吃进
/// store 每拍的所有 @Published 发布（objectWillChange 不分字段），换轻量源后
/// 本视图只在连接状态真实翻转时才重算。
private struct SidebarFooter: View {
    @ObservedObject private var conn = ConnectionFlag.shared
    @State private var powerHover = false

    private var statusColor: Color { conn.connected ? Theme.green : Theme.red }

    var body: some View {
        HStack(spacing: 10) {
            // 状态指示灯：外圈柔光 + 实心圆点
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.14))
                    .frame(width: 22, height: 22)
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                    .shadow(color: statusColor.opacity(0.65), radius: 4, x: 0, y: 0)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text("核心服务")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(conn.connected ? "运行正常" : "连接中断")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(conn.connected ? Color.primary.opacity(0.86) : statusColor)
            }
            .help(conn.connected ? "SkyCC 后台服务已连接" : "SkyCC 后台服务未连接")

            Spacer(minLength: 0)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 1, height: 24)
                .padding(.vertical, 2)

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(powerHover ? Color.white : Color.secondary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(powerHover ? AnyShapeStyle(SkyCCMTheme.accentGradient) : AnyShapeStyle(Color.primary.opacity(0.055)))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(powerHover ? Color.white.opacity(0.25) : Color.primary.opacity(0.07), lineWidth: 0.7)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { powerHover = $0 }
            .animation(.easeOut(duration: 0.14), value: powerHover)
            .help("退出控制台")
            .accessibilityLabel("退出 SkyCC 控制台")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        // 2026-12-18：去掉左下角状态模块的独立底板/描边/阴影，直接融入侧栏背景
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }
}
