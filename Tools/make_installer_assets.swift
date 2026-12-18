// ============================================================================
// make_installer_assets.swift —— 生成 pkg 安装器的视觉素材（Next 视觉）
//
// 产物（写入 templates/installer-assets/）：
//   background.png       Installer 窗口背景 · 浅色（1280×800）
//   background-dark.png  Installer 窗口背景 · 深色（1280×800）
//   welcome.html         「欢迎」页
//   conclusion.html      「安装完成」页
//   license.html         开源组件声明（GPL-2.0 署名，必须同意）
//
// 用法：swift Tools/make_installer_assets.swift <项目根目录>
//
// 布局实测约束（macOS 26 Installer）：
//   Installer 会在背景上叠左侧栏（约占宽 30%、高上半段）和右侧文字卡
//   （几乎不透明），因此背景保持低对比度淡雅底，品牌标固定在左下角，
//   不在左侧画大面积深色板。HTML 页面用 CSS 变量 + prefers-color-scheme
//   跟随系统深浅外观，并带 __VERSION__ 占位符（build-swift.sh 打包时注入）。
// ============================================================================

import AppKit

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("用法: swift make_installer_assets.swift <项目根目录>")
    exit(1)
}
let root = args[1]
let outDir = root + "/templates/installer-assets"

let W = 1280.0, H = 800.0

func makeRep() -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    return rep
}
func begin(_ rep: NSBitmapImageRep) {
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
}
func end() { NSGraphicsContext.restoreGraphicsState() }

func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0, alpha: alpha)
}

// 径向晕染（CG 径向渐变，边界自然衰减无硬边）
func softWash(_ color: NSColor, center: NSPoint, radius: Double, alpha: CGFloat) {
    guard let cg = NSGraphicsContext.current?.cgContext,
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let grad = CGGradient(colorsSpace: space,
                                colors: [color.withAlphaComponent(alpha).cgColor,
                                         color.withAlphaComponent(0).cgColor] as CFArray,
                                locations: [0, 1]) else { return }
    cg.drawRadialGradient(grad, startCenter: center, startRadius: 0,
                          endCenter: center, endRadius: CGFloat(radius), options: [])
}

func drawBackground(dark: Bool) -> NSBitmapImageRep {
    let rep = makeRep()
    begin(rep)

    // 全幅底：Next 冷色调，上浅下深（深色）/ 上冷白下浅灰蓝（浅色）
    let baseTop = dark ? c(0x242833) : c(0xF6F8FC)
    let baseBottom = dark ? c(0x111318) : c(0xEBF0F8)
    if let g = NSGradient(colors: [baseTop, baseBottom]) {
        g.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)
    }

    // 蓝紫晕染（低对比，压在文字卡/侧栏底下不影响可读性）
    let blue = c(dark ? 0x4F8AFF : 0x3D7BF5)
    let purple = c(dark ? 0x8561FF : 0x7A5CF0)
    let cyan = c(dark ? 0x2BB8D4 : 0x2BA7C9)
    softWash(blue, center: NSPoint(x: W * 0.13, y: H * 0.10), radius: 430,
             alpha: dark ? 0.20 : 0.13)   // 左下（品牌标后面）
    softWash(purple, center: NSPoint(x: W * 0.90, y: H * 0.06), radius: 380,
             alpha: dark ? 0.16 : 0.10)   // 右下角
    softWash(cyan, center: NSPoint(x: W * 0.72, y: H * 0.99), radius: 320,
             alpha: dark ? 0.06 : 0.07)   // 右上角

    // 极淡点阵纹理
    let dotColor = dark ? c(0xFFFFFF, 0.045) : c(0x16325C, 0.045)
    dotColor.setFill()
    var dy = 14.0
    while dy < H {
        var dx = 14.0
        while dx < W {
            NSBezierPath(ovalIn: NSRect(x: dx - 1, y: dy - 1, width: 2, height: 2)).fill()
            dx += 28
        }
        dy += 28
    }

    // 品牌标：左下角（侧栏条目与文字卡都不占的区域）
    let brandX = 56.0
    if let combo = NSImage(contentsOfFile: root + "/brand/Brand/Wordmark/logo-combo-horizontal-transparent.png") {
        let w = 300.0
        let h = w * 640.0 / 1639.0
        let rect = NSRect(x: brandX, y: 268, width: w, height: h)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: dark ? 0.60 : 0.22)
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.set()
        combo.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSShadow().set()
    }

    let subColor = dark ? NSColor(white: 1, alpha: 0.66) : c(0x4F6382, 1)
    let sub = NSAttributedString(string: "性能 · 散热 · 灯效 · 驱动", attributes: [
        .font: NSFont.systemFont(ofSize: 16, weight: .medium),
        .foregroundColor: subColor
    ])
    sub.draw(at: NSPoint(x: brandX + 3, y: 216))

    let tagline = NSAttributedString(string: "Intel® NUC 9 Extreme Laptop Kit", attributes: [
        .font: NSFont.systemFont(ofSize: 12, weight: .regular),
        .foregroundColor: subColor.withAlphaComponent(0.60)
    ])
    tagline.draw(at: NSPoint(x: brandX + 3, y: 192))

    end()
    return rep
}

// ----------------------------------------------------------------------------
// HTML 页面（CSS 变量 + prefers-color-scheme 跟随系统深浅外观）
// ----------------------------------------------------------------------------

let sharedCSS = """
    body {
        font-family: -apple-system, "PingFang SC", "Helvetica Neue", sans-serif;
        font-size: 12.5px;
        line-height: 1.6;
        margin: 0;
        padding: 0;
    }
    .eyebrow {
        color: #3d7bf5;
        font-size: 10.5px;
        font-weight: 700;
        letter-spacing: 1px;
        margin-bottom: 3px;
    }
    h1 {
        font-size: 23px;
        font-weight: 700;
        margin: 0 0 4px 0;
    }
    .accent { color: #3d7bf5; }
    .lead {
        margin: 0 0 11px 0;
        color: #808b9c;
        font-size: 12px;
    }
    table.feature { border-collapse: collapse; margin: 0 0 6px 0; }
    td.dot {
        color: #3d7bf5;
        font-size: 10px;
        padding: 3px 9px 0 0;
        vertical-align: top;
    }
    .feature b {
        display: block;
        font-size: 12.5px;
        font-weight: 600;
        line-height: 1.4;
    }
    .feature .sub {
        display: block;
        color: #8a94a6;
        font-size: 11.5px;
        line-height: 1.45;
    }
    .note {
        margin: 10px 0 0 0;
        color: #c07a00;
        font-size: 12px;
        font-weight: 600;
    }
    .doneBadge {
        color: #3d7bf5;
        font-size: 30px;
        font-weight: 700;
        line-height: 1.1;
        margin-bottom: 2px;
    }
    .thanks {
        margin: 10px 0 0 0;
        color: #3d7bf5;
        font-size: 12px;
        font-weight: 600;
    }
    .license h1 { font-size: 20px; margin-bottom: 8px; }
    .license h2 {
        color: #3d7bf5;
        font-size: 13.5px;
        font-weight: 600;
        margin: 13px 0 4px 0;
    }
    .license p { margin: 5px 0; }
    .license a { color: #3d7bf5; text-decoration: none; }
    .license .mono {
        font-family: "SF Mono", Menlo, monospace;
        font-size: 11.5px;
        color: #3d7bf5;
    }
"""

func pageHTML(_ title: String, _ body: String, extraClass: String = "") -> String {
    """
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
    <meta charset="utf-8">
    <title>\(title)</title>
    <style>
    \(sharedCSS)
    </style>
    </head>
    <body class="\(extraClass)">
    \(body)
    </body>
    </html>
    """
}

let welcomeHTML = pageHTML("欢迎安装 Sky CC", """
    <div class="eyebrow">SKY CC · __VERSION__</div>
    <h1>欢迎安装 <span class="accent">Sky CC</span></h1>
    <p class="lead">Intel® NUC 9 Extreme Laptop Kit 控制中心</p>

    <table class="feature" width="100%">
      <tr>
        <td class="dot">●</td>
        <td><b>安装到「应用程序」</b><span class="sub">自动替换旧版本，无需手动卸载</span></td>
      </tr>
    </table>
    <table class="feature" width="100%">
      <tr>
        <td class="dot">●</td>
        <td><b>配置后台组件</b><span class="sub">EC 内核扩展、风扇守护进程与 GPU 路由库</span></td>
      </tr>
    </table>
    <table class="feature" width="100%">
      <tr>
        <td class="dot">●</td>
        <td><b>保留个人设置</b><span class="sub">风扇曲线、灯效与软件记忆原样保留</span></td>
      </tr>
    </table>

    <p class="note">🔒 安装过程需要输入一次管理员密码。</p>
    """)

let conclusionHTML = pageHTML("安装完成", """
    <div class="doneBadge">✓</div>
    <h1>安装完成</h1>
    <p class="lead">Sky CC __VERSION__ 已安装到「应用程序」文件夹。</p>

    <table class="feature" width="100%">
      <tr>
        <td class="dot">●</td>
        <td><b>菜单栏实时监测</b><span class="sub">菜单栏右上角点击图标查看实时数据</span></td>
      </tr>
    </table>
    <table class="feature" width="100%">
      <tr>
        <td class="dot">●</td>
        <td><b>主窗口控制中心</b><span class="sub">管理散热、灯效与驱动</span></td>
      </tr>
    </table>
    <table class="feature" width="100%">
      <tr>
        <td class="dot">●</td>
        <td><b>首次安装需重启</b><span class="sub">内核扩展将在重启后自动加载</span></td>
      </tr>
    </table>

    <p class="thanks">感谢使用 Sky CC</p>
    """)

let licenseHTML = pageHTML("软件许可与开源组件声明", """
    <h1>软件许可与开源组件声明</h1>

    <p>Sky CC（主程序、后台组件与安装器）仅供配套机型内部使用，未经许可不得再分发。
    本页声明其中用到的第三方开源组件及其许可条款。</p>

    <h2>GNU General Public License v2.0 组件</h2>

    <p><b>TongfangEnhancer</b> — Copyright (C) 2019 kirainmoe (Kai Ren)<br>
    项目地址：<a href="https://github.com/kirainmoe/TongfangEnhancer">github.com/kirainmoe/TongfangEnhancer</a></p>

    <p>SkyCCEC.kext（内核扩展，负责 EC / WMI 通道）的通信协议基于
    TongfangEnhancer 项目还原并重新实现：WMI 方法封装（_WDG 解析、WMBC 事务）、
    EC 邮箱读写与风扇档位寄存器均源自该项目的公开源码与接口约定。</p>

    <p>依照 GNU General Public License 第 2 版（GPL-2.0）的要求，该内核扩展的
    实现源码已随本项目一并提供（仓库 <span class="mono">Sources/ECDriver/</span>
    目录），任何人可依据 GPL-2.0 条款获取、修改与再分发；本程序不提供任何担保。
    GPL-2.0 协议全文见
    <a href="https://www.gnu.org/licenses/old-licenses/gpl-2.0.html">gnu.org/licenses/old-licenses/gpl-2.0.html</a>。</p>

    <h2>其他说明</h2>

    <p>其余组成部分（SwiftUI 主程序、硬件后端、命令行助手与安装器视觉素材）
    为本项目原创，不基于第三方开源代码。</p>

    <p>本工具为社区作品，与英特尔（Intel）官方无关，亦未获得任何官方认可；
    修改内核扩展与电源管理参数存在一定风险，安装即表示你已了解上述内容
    并自行承担使用后果。</p>
    """, extraClass: "license")

// 写盘
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let bgLight = drawBackground(dark: false)
let bgDark = drawBackground(dark: true)
try! bgLight.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: outDir + "/background.png"))
try! bgDark.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: outDir + "/background-dark.png"))
try! welcomeHTML.write(to: URL(fileURLWithPath: outDir + "/welcome.html"), atomically: true, encoding: .utf8)
try! conclusionHTML.write(to: URL(fileURLWithPath: outDir + "/conclusion.html"), atomically: true, encoding: .utf8)
try! licenseHTML.write(to: URL(fileURLWithPath: outDir + "/license.html"), atomically: true, encoding: .utf8)
print("已生成 background.png / background-dark.png / welcome.html / conclusion.html / license.html → \(outDir)")