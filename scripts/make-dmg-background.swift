#!/usr/bin/env swift
import AppKit
import Foundation

// Renders the Poement disk-image background at 2x (1320 x 840 px = 660 x 420 pt).
// The artwork follows the app icon: warm paper, a red seal, and faint ink mountains.

let pointWidth: CGFloat = 660
let pointHeight: CGFloat = 420
let scale: CGFloat = 2

let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Resources/dmg-background.png"

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        calibratedRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

let ink = color(0x2B2620)
let muted = color(0x74695C)
let faint = color(0x9B8F80)
let sealRed = color(0xA94238)
let paperTop = color(0xFDFAF3)
let paperBottom = color(0xF2EADC)

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(pointWidth * scale),
    pixelsHigh: Int(pointHeight * scale),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
rep.size = NSSize(width: pointWidth, height: pointHeight)

NSGraphicsContext.saveGraphicsState()
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = context
// The bitmap rep's size (660 x 420 pt for 1320 x 840 px) already applies the 2x
// backing scale, so draw in points without an extra CTM scale.

func y(_ top: CGFloat) -> CGFloat { pointHeight - top }

func drawText(
    _ text: String,
    font: NSFont,
    color: NSColor,
    top: CGFloat,
    centeredAt centerX: CGFloat? = nil,
    left: CGFloat? = nil,
    right: CGFloat? = nil,
    kern: CGFloat = 0,
    alignment: NSTextAlignment = .center
) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = centerX != nil ? .center : (right != nil ? .right : .left)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .kern: kern,
        .paragraphStyle: paragraph
    ]
    let attributed = NSAttributedString(string: text, attributes: attrs)
    let size = attributed.size()
    let x: CGFloat
    if let centerX {
        x = centerX - size.width / 2
    } else if let right {
        x = right - size.width
    } else {
        x = left ?? 0
    }
    attributed.draw(in: NSRect(x: x, y: y(top) - size.height, width: size.width + 4, height: size.height + 2))
}

func font(_ name: String, _ size: CGFloat, fallback: String = "Helvetica Neue") -> NSFont {
    NSFont(name: name, size: size) ?? NSFont(name: fallback, size: size) ?? NSFont.systemFont(ofSize: size)
}

func drawVerticalText(
    _ text: String,
    x: CGFloat,
    top: CGFloat,
    font: NSFont,
    color: NSColor,
    characterSpacing: CGFloat = 2.5
) {
    var cursor = top
    for character in text {
        if character == " " {
            cursor += 7
            continue
        }
        let attributed = NSAttributedString(string: String(character), attributes: [
            .font: font,
            .foregroundColor: color
        ])
        let size = attributed.size()
        attributed.draw(at: NSPoint(x: x - size.width / 2, y: y(cursor) - size.height))
        cursor += size.height + characterSpacing
    }
}

// MARK: - Paper

let paperGradient = NSGradient(starting: paperTop, ending: paperBottom)!
paperGradient.draw(in: NSRect(x: 0, y: 0, width: pointWidth, height: pointHeight), angle: -90)

// Deterministic paper grain.
var seed: UInt64 = 0x5EED_2026
func randomUnit() -> CGFloat {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat((seed >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF)
}
for _ in 0..<15000 {
    let x = randomUnit() * pointWidth
    let top = randomUnit() * pointHeight
    let alpha = 0.006 + randomUnit() * 0.016
    NSColor(calibratedWhite: randomUnit() > 0.5 ? 0.42 : 0.92, alpha: alpha).setFill()
    NSRect(x: x, y: y(top), width: 0.8, height: 0.8).fill()
}

// A barely visible warm vignette keeps the edges from looking flat.
let vignette = NSGradient(colors: [
    NSColor.clear,
    color(0xC7B59B, alpha: 0.10)
])!
vignette.draw(in: NSRect(x: 0, y: 0, width: pointWidth, height: pointHeight), relativeCenterPosition: .zero)

// MARK: - Ink mountains

func ridge(_ points: [(CGFloat, CGFloat)], alpha: CGFloat, tint: NSColor) {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: -20, y: y(432)))
    for (index, p) in points.enumerated() {
        if index == 0 {
            path.line(to: NSPoint(x: p.0, y: y(p.1)))
        } else {
            path.line(to: NSPoint(x: p.0, y: y(p.1)))
        }
    }
    path.line(to: NSPoint(x: 690, y: y(432)))
    path.close()
    tint.withAlphaComponent(alpha).setFill()
    path.fill()
}

ridge([
    (0, 402), (48, 384), (98, 394), (150, 358), (196, 378), (248, 348),
    (298, 370), (346, 352), (402, 372), (458, 342), (512, 364), (566, 350),
    (616, 370), (660, 356)
], alpha: 0.085, tint: color(0x71817F))

ridge([
    (-20, 418), (42, 402), (96, 412), (152, 386), (210, 408), (266, 382),
    (326, 404), (386, 384), (444, 406), (504, 388), (560, 408), (614, 392),
    (680, 410)
], alpha: 0.11, tint: color(0x5F7474))

// Mist is omitted: a one-sided gradient leaves a visible band across the paper.

// MARK: - Faint vertical poem columns (edges)

drawVerticalText(
    "山静似太古  日长如小年",
    x: 632,
    top: 116,
    font: font("Songti SC", 9.8, fallback: "STSong"),
    color: ink.withAlphaComponent(0.075),
    characterSpacing: 2.2
)

drawVerticalText(
    "清风徐来  水波不兴",
    x: 26,
    top: 158,
    font: font("Songti SC", 9.2, fallback: "STSong"),
    color: ink.withAlphaComponent(0.055),
    characterSpacing: 2.0
)

// MARK: - Brand

// Small seal above the wordmark.
let sealRect = NSRect(x: pointWidth / 2 - 15, y: y(48), width: 30, height: 30)
let sealPath = NSBezierPath(roundedRect: sealRect, xRadius: 4, yRadius: 4)
sealRed.withAlphaComponent(0.94).setFill()
sealPath.fill()
let sealText = NSAttributedString(string: "詩", attributes: [
    .font: font("Songti SC", 18, fallback: "STSong"),
    .foregroundColor: color(0xFFF8EC)
])
let sealTextSize = sealText.size()
sealText.draw(at: NSPoint(x: sealRect.midX - sealTextSize.width / 2, y: sealRect.midY - sealTextSize.height / 2 + 0.5))

drawText("Poement", font: font("Didot", 42, fallback: "Georgia"), color: ink, top: 60, centeredAt: pointWidth / 2, kern: 1.2)
drawText("片 刻 · 诗", font: font("Songti SC", 14.5, fallback: "STSong"), color: muted, top: 108, centeredAt: pointWidth / 2, kern: 1.8)
drawText("A poem. A moment.", font: font("Didot-Italic", 11.5, fallback: "Georgia-Italic"), color: faint, top: 130, centeredAt: pointWidth / 2, kern: 0.7)

// Hairline divider with a tiny seal-red diamond.
let dividerY = y(151)
let divider = NSBezierPath()
divider.move(to: NSPoint(x: 242, y: dividerY))
divider.line(to: NSPoint(x: 309, y: dividerY))
divider.move(to: NSPoint(x: 351, y: dividerY))
divider.line(to: NSPoint(x: 418, y: dividerY))
divider.lineWidth = 0.8
color(0xD3C6B2).setStroke()
divider.stroke()

let diamond = NSBezierPath()
diamond.move(to: NSPoint(x: 330, y: dividerY + 4))
diamond.line(to: NSPoint(x: 334, y: dividerY))
diamond.line(to: NSPoint(x: 330, y: dividerY - 4))
diamond.line(to: NSPoint(x: 326, y: dividerY))
diamond.close()
sealRed.withAlphaComponent(0.7).setFill()
diamond.fill()

// MARK: - Drag arrow

let arrowStart = NSPoint(x: 258, y: y(210))
let arrowEnd = NSPoint(x: 398, y: y(210))
let arrow = NSBezierPath()
arrow.move(to: arrowStart)
arrow.curve(
    to: arrowEnd,
    controlPoint1: NSPoint(x: 304, y: y(188)),
    controlPoint2: NSPoint(x: 352, y: y(232))
)

// Wide, low-opacity under-stroke suggests a brush.
arrow.lineWidth = 9
arrow.lineCapStyle = .round
sealRed.withAlphaComponent(0.055).setStroke()
arrow.stroke()

arrow.lineWidth = 1.7
sealRed.withAlphaComponent(0.62).setStroke()
arrow.stroke()

let head = NSBezierPath()
head.move(to: NSPoint(x: arrowEnd.x + 1, y: arrowEnd.y))
head.line(to: NSPoint(x: arrowEnd.x - 9, y: arrowEnd.y + 6.5))
head.line(to: NSPoint(x: arrowEnd.x - 6.5, y: arrowEnd.y))
head.line(to: NSPoint(x: arrowEnd.x - 9, y: arrowEnd.y - 6.5))
head.close()
sealRed.withAlphaComponent(0.68).setFill()
head.fill()

// Two tiny ink dots trailing the arrow tail.
for (dx, dy, r, a) in [(236.0, 228.0, 1.8, 0.18), (226.0, 238.0, 1.1, 0.10)] {
    sealRed.withAlphaComponent(CGFloat(a)).setFill()
    NSBezierPath(ovalIn: NSRect(x: dx, y: y(dy), width: r * 2, height: r * 2)).fill()
}

// MARK: - Instructions

drawText("拖入「应用程序」", font: font("Songti SC", 14, fallback: "STSong"), color: muted, top: 252, centeredAt: pointWidth / 2, kern: 1.2)
drawText("Drag Poement into Applications", font: font("Didot-Italic", 10.5, fallback: "Georgia-Italic"), color: faint, top: 274, centeredAt: pointWidth / 2, kern: 0.3)

// MARK: - Footer

let footerLineY = y(356)
let footerLine = NSBezierPath()
footerLine.move(to: NSPoint(x: 72, y: footerLineY))
footerLine.line(to: NSPoint(x: 588, y: footerLineY))
footerLine.lineWidth = 0.6
color(0xD8CBB7).setStroke()
footerLine.stroke()

drawText("macOS 14+  ·  Universal", font: font("Didot", 9.5, fallback: "Georgia"), color: faint, top: 372, left: 72, kern: 0.2)
drawText("github.com/panda-star357/poement", font: font("Didot", 9.5, fallback: "Georgia"), color: faint, top: 372, right: 588, kern: 0.1)
drawText("首次打开如被拦截：右键点按 → 打开      First launch blocked? Right-click the app → Open",
         font: font("Songti SC", 8.2, fallback: "Helvetica Neue"), color: faint.withAlphaComponent(0.9), top: 398, centeredAt: pointWidth / 2, kern: 0.1)

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Could not render PNG\n", stderr)
    exit(1)
}
let url = URL(fileURLWithPath: outputPath)
try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
do {
    try png.write(to: url)
    print("Wrote \(outputPath) (\(rep.pixelsWide)x\(rep.pixelsHigh), \(Int(pointWidth))x\(Int(pointHeight)) pt)")
} catch {
    fputs("Could not write \(outputPath): \(error)\n", stderr)
    exit(1)
}
