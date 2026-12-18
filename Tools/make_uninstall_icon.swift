// ============================================================================
// make_uninstall_icon.swift —— 生成「卸载 Sky CC.app」的图标（Next 视觉）
//
// 产物：templates/UninstallApp/AppIcon.icns
//      （内部用 iconutil 打包 iconset；另出 preview.png 方便查看）
//
// 设计：深色底上红橙渐变圆角方块（危险操作语义）+ 白色 trash.fill 图标
// ============================================================================

import AppKit

let root = CommandLine.arguments.count >= 2 ? CommandLine.arguments[1] : "."
let outDir = root + "/templates/UninstallApp"
let iconset = "/tmp/SkyCCUninstall.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
try? FileManager.default.removeItem(atPath: iconset)
try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

func c(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func drawIcon(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let s = CGFloat(pixels) / 1024.0
    ctx.cgContext.scaleBy(x: s, y: s)

    // 主体圆角方块（macOS 图标标准留边 ~100）
    let inset: CGFloat = 196
    let rect = NSRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
    let path = NSBezierPath(roundedRect: rect, xRadius: 140, yRadius: 140)

    // 外阴影
    let sh = NSShadow()
    sh.shadowColor = NSColor(white: 0, alpha: 0.38)
    sh.shadowBlurRadius = 30
    sh.shadowOffset = NSSize(width: 0, height: -14)
    sh.set()
    c(0xD93B4A).setFill()
    path.fill()
    NSShadow().set()

    // 红橙渐变
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    if let g = NSGradient(colors: [c(0xFF8A6E), c(0xF0534C), c(0xC9314B)]) {
        g.draw(in: rect, angle: -90)
    }
    // 高光
    let hi = NSBezierPath(ovalIn: NSRect(x: 205, y: 555, width: 430, height: 360))
    if let g = NSGradient(colors: [c(0xFFFFFF, 0.30), c(0xFFFFFF, 0)]) {
        g.draw(in: hi, relativeCenterPosition: NSPoint(x: 0, y: 0))
    }
    // 细描边
    c(0xFFFFFF, 0.28).setStroke()
    let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 138, yRadius: 138)
    inner.lineWidth = 3
    inner.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // 白色垃圾桶字形（纯矢量绘制，保证各尺寸清晰）
    let gs = NSShadow()
    gs.shadowColor = NSColor(red: 0.35, green: 0.02, blue: 0.05, alpha: 0.40)
    gs.shadowBlurRadius = 14
    gs.shadowOffset = NSSize(width: 0, height: -7)
    gs.set()

    NSColor.white.setFill()
    NSColor.white.setStroke()

    // 提手（圆角环）
    let handle = NSBezierPath(roundedRect: NSRect(x: 452, y: 646, width: 120, height: 64),
                              xRadius: 28, yRadius: 28)
    handle.lineWidth = 24
    handle.stroke()

    // 桶盖
    let lid = NSBezierPath(roundedRect: NSRect(x: 324, y: 618, width: 376, height: 38),
                           xRadius: 19, yRadius: 19)
    lid.fill()

    // 桶身（上宽下窄，底角圆润）+ 三条镂空竖槽（evenOdd）
    let body = NSBezierPath()
    body.move(to: NSPoint(x: 364, y: 600))
    body.line(to: NSPoint(x: 660, y: 600))
    body.line(to: NSPoint(x: 630, y: 336))
    body.curve(to: NSPoint(x: 596, y: 304), controlPoint1: NSPoint(x: 628, y: 318),
               controlPoint2: NSPoint(x: 614, y: 304))
    body.line(to: NSPoint(x: 428, y: 304))
    body.curve(to: NSPoint(x: 394, y: 336), controlPoint1: NSPoint(x: 410, y: 304),
               controlPoint2: NSPoint(x: 396, y: 318))
    body.close()
    for cx in [452.0, 512.0, 572.0] {
        let slot = NSBezierPath(roundedRect: NSRect(x: cx - 12, y: 352, width: 24, height: 200),
                                xRadius: 12, yRadius: 12)
        body.append(slot)
    }
    body.windingRule = .evenOdd
    body.fill()

    NSShadow().set()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let specs: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
var cache: [Int: NSBitmapImageRep] = [:]
for (name, px) in specs {
    let rep = cache[px] ?? drawIcon(pixels: px)
    cache[px] = rep
    writePNG(rep, "\(iconset)/\(name).png")
}
let preview = drawIcon(pixels: 512)
writePNG(preview, outDir + "/icon-preview.png")

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset, "-o", outDir + "/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
guard p.terminationStatus == 0 else { print("iconutil 失败"); exit(1) }
try? FileManager.default.removeItem(atPath: iconset)
print("已生成 \(outDir)/AppIcon.icns")