// ============================================================================
// make_dmg_assets.swift —— 生成 DMG 磁盘映像窗口背景（Next 视觉）
//
// 产物（写入 templates/dmg-assets/）：
//   background.png       660×420  1x
//   background@2x.png    1320×840 2x
//   background.tiff      HiDPI 合并（Finder 背景用）
//
// 用法：swift Tools/make_dmg_assets.swift <项目根目录>
//
// 设计（2026-12-19，对齐主程序 Next 深色玻璃语言）：
//   · 深色上浅下深底 + 蓝紫两团晕染 + 极淡点阵
//   · 顶部居中 Sky CC 字标 + 机型副标
//   · 中间留给「Sky CC 安装器」图标（Finder 摆放）
//   · 底部居中胶囊提示「双击「Sky CC 安装器」开始安装」
// ============================================================================

import AppKit

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("用法: swift make_dmg_assets.swift <项目根目录>")
    exit(1)
}
let root = args[1]
let outDir = root + "/templates/dmg-assets"

let LW = 660.0, LH = 420.0

func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0, alpha: alpha)
}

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

func centered(_ text: String, font: NSFont, color: NSColor, centerX: CGFloat, baselineY: CGFloat) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    let s = NSAttributedString(string: text, attributes: attrs)
    let size = s.size()
    s.draw(at: NSPoint(x: centerX - size.width / 2, y: baselineY))
}

func drawBackground(scale s: CGFloat) -> NSBitmapImageRep {
    let pxW = Int(LW * Double(s)), pxH = Int(LH * Double(s))
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pxW, height: pxH)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.scaleBy(x: s, y: s)   // 之后全部按 660×420 逻辑坐标绘制（矢量字体/渐变保持清晰）

    // 1) 全幅底：上深下更深的冷黑渐变
    if let g = NSGradient(colors: [c(0x242832), c(0x111318)]) {
        g.draw(in: NSRect(x: 0, y: 0, width: LW, height: LH), angle: -90)
    }

    // 2) 蓝紫晕染
    softWash(c(0x4F8AFF), center: NSPoint(x: 96, y: 330), radius: 300, alpha: 0.24)
    softWash(c(0x8561FF), center: NSPoint(x: 585, y: 78), radius: 320, alpha: 0.20)
    softWash(c(0x2BB8D4), center: NSPoint(x: 600, y: 392), radius: 180, alpha: 0.08)
    softWash(c(0x4F8AFF), center: NSPoint(x: 330, y: 240), radius: 170, alpha: 0.10)

    // 3) 极淡点阵纹理
    let dot = c(0xFFFFFF, 0.045)
    dot.setFill()
    var dy = 12.0
    while dy < LH {
        var dx = 12.0
        while dx < LW {
            NSBezierPath(ovalIn: NSRect(x: dx - 0.8, y: dy - 0.8, width: 1.6, height: 1.6)).fill()
            dx += 22
        }
        dy += 22
    }

    // 4) 顶部：字标 + 机型副标
    if let wm = NSImage(contentsOfFile: root + "/brand/Brand/Wordmark/wordmark-only-transparent.png") {
        let w = 168.0
        let h = w * 450.0 / 1303.0   // ≈58
        let rect = NSRect(x: (LW - w) / 2, y: LH - 30 - h, width: w, height: h)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.55)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.set()
        wm.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSShadow().set()
    }
    centered("Intel® NUC 9 Extreme Laptop Kit · 控制中心",
             font: NSFont.systemFont(ofSize: 11, weight: .medium),
             color: c(0xFFFFFF, 0.44),
             centerX: LW / 2, baselineY: LH - 30 - 58 - 22)

    // 5) 图标名称的「名牌」底板（Finder 浅色外观下标签是黑色文字，
    //    直接压在深色背景上几乎看不清；垫一层浅色半透明胶囊托住）
    func labelPlate(_ text: String, centerX: CGFloat, centerTopY: CGFloat) {
        let f = NSFont.systemFont(ofSize: 11, weight: .regular)
        let s = NSAttributedString(string: text, attributes: [.font: f])
        let textW = s.size().width
        let plateW = textW * 1.20 + 28
        let plateH = 22.0
        let rect = NSRect(x: centerX - plateW / 2, y: centerTopY - plateH / 2,
                          width: plateW, height: plateH)
        let path = NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: 0.30)
        sh.shadowBlurRadius = 7
        sh.shadowOffset = NSSize(width: 0, height: -2)
        sh.set()
        c(0xF5F7FB, 0.90).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        c(0xFFFFFF, 0.55).setStroke()
        path.lineWidth = 0.7
        path.stroke()
    }
    // 与 Finder 中设置一致：安装器图标（换行 y≈259）、卸载脚本（y≈373）
    labelPlate("Sky CC 安装器", centerX: 329, centerTopY: LH - 255)
    labelPlate("卸载 Sky CC", centerX: 81, centerTopY: LH - 369)

    // 6) 底部提示胶囊
    let pillW = 286.0, pillH = 30.0
    let pill = NSRect(x: (LW - pillW) / 2, y: 38, width: pillW, height: pillH)
    let pillPath = NSBezierPath(roundedRect: pill, xRadius: 15, yRadius: 15)
    c(0xFFFFFF, 0.065).setFill()
    pillPath.fill()
    c(0xFFFFFF, 0.14).setStroke()
    pillPath.lineWidth = 0.8
    pillPath.stroke()

    // 渐变小圆点 + 文字
    let dotIcon = NSBezierPath(ovalIn: NSRect(x: pill.minX + 16, y: pill.midY - 3, width: 6, height: 6))
    if let g = NSGradient(colors: [c(0x4F8AFF), c(0x8561FF)]) {
        g.draw(in: dotIcon, angle: 0)
    }
    let hint = NSAttributedString(string: "双击「Sky CC 安装器」开始安装", attributes: [
        .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
        .foregroundColor: c(0xFFFFFF, 0.84),
    ])
    let hs = hint.size()
    hint.draw(at: NSPoint(x: pill.midX - hs.width / 2 + 5, y: pill.midY - hs.height / 2))

    // 6) 底部左侧：卸载工具区域分隔（提示用户左下是卸载脚本）
    let sepY = 86.0
    let line = NSBezierPath()
    line.move(to: NSPoint(x: 173, y: 34))
    line.line(to: NSPoint(x: 173, y: sepY + 22))
    c(0xFFFFFF, 0.07).setStroke()
    line.lineWidth = 0.8
    line.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let rep1 = drawBackground(scale: 1)
let rep2 = drawBackground(scale: 2)
guard let png1 = rep1.representation(using: .png, properties: [:]),
      let png2 = rep2.representation(using: .png, properties: [:]) else {
    print("PNG 编码失败"); exit(1)
}
try! png1.write(to: URL(fileURLWithPath: outDir + "/background.png"))
try! png2.write(to: URL(fileURLWithPath: outDir + "/background@2x.png"))
print("已生成 background.png / background@2x.png → \(outDir)")