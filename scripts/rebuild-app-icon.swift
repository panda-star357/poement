#!/usr/bin/env swift
import AppKit
import Foundation

// Removes the heavy dark halo baked into the original artwork and rebuilds the
// icon on the native macOS grid: a ~83% squircle with a soft, downward shadow.
// The red thread above the paper is preserved; the loop stays transparent.

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    fputs("Usage: rebuild-app-icon.swift <input-1024.png> <output-1024.png>\n", stderr)
    exit(1)
}
let inputPath = arguments[1]
let outputPath = arguments[2]

guard let sourceImage = NSImage(contentsOfFile: inputPath),
      let sourceRep = NSBitmapImageRep(data: sourceImage.tiffRepresentation!) else {
    fputs("Could not read \(inputPath)\n", stderr)
    exit(1)
}
let width = sourceRep.pixelsWide
let height = sourceRep.pixelsHigh
guard width == height else {
    fputs("Expected a square icon, got \(width)x\(height)\n", stderr)
    exit(1)
}

// Locate the baked-in red hanging thread. It is a charming detail at large
// sizes but reads as a stray red speck in the Dock; remove it and inpaint the
// paper so the icon is a clean, native-shaped squircle.
var threadBounds: [Int: (minX: Int, maxX: Int)] = [:]
for y in 70..<min(height, 220) {
    var minX = width
    var maxX = -1
    for x in 600..<min(width, 820) {
        guard let c = sourceRep.colorAt(x: x, y: y) else { continue }
        let r = c.redComponent
        let g = c.greenComponent
        let b = c.blueComponent
        if c.alphaComponent > 0.25 && r > 0.30 && r > g * 1.25 && r > b * 1.25 {
            minX = min(minX, x)
            maxX = max(maxX, x)
        }
    }
    if maxX >= minX {
        threadBounds[y] = (minX, maxX)
    }
}

let paperColor = NSColor(calibratedRed: 0.965, green: 0.953, blue: 0.925, alpha: 1)

// Rebuild the paper-square silhouette row by row. The baked-in shadow and the
// hanging thread are both dropped; at Dock sizes the thread reads as a stray
// red speck, while the seal and ink mountains carry the identity. Narrow rows
// cannot be the paper square.
var keep = [Bool](repeating: false, count: width * height)
for y in 0..<height {
    var opaqueMin = width
    var opaqueMax = -1
    for x in 0..<width {
        if let c = sourceRep.colorAt(x: x, y: y), c.alphaComponent > 0.88 {
            opaqueMin = min(opaqueMin, x)
            opaqueMax = max(opaqueMax, x)
        }
    }
    if opaqueMax - opaqueMin > 50 {
        for x in opaqueMin...opaqueMax {
            keep[y * width + x] = true
        }
    }
}

let maskedRep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: width,
    pixelsHigh: height,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
maskedRep.size = NSSize(width: width, height: height)

for y in 0..<height {
    for x in 0..<width where keep[y * width + x] {
        var color = sourceRep.colorAt(x: x, y: y) ?? paperColor
        if let bounds = threadBounds[y] {
            let fillMin = max(0, bounds.minX - 9)
            let fillMax = min(width - 1, bounds.maxX + 9)
            if x >= fillMin && x <= fillMax {
                let leftX = max(0, bounds.minX - 18)
                let rightX = min(width - 1, bounds.maxX + 18)
                let left = sourceRep.colorAt(x: leftX, y: y).flatMap { $0.alphaComponent > 0.8 ? $0 : nil } ?? paperColor
                let right = sourceRep.colorAt(x: rightX, y: y).flatMap { $0.alphaComponent > 0.8 ? $0 : nil } ?? paperColor
                let t = fillMax > fillMin ? CGFloat(x - fillMin) / CGFloat(fillMax - fillMin) : 0.5
                color = NSColor(
                    calibratedRed: left.redComponent * (1 - t) + right.redComponent * t,
                    green: left.greenComponent * (1 - t) + right.greenComponent * t,
                    blue: left.blueComponent * (1 - t) + right.blueComponent * t,
                    alpha: 1
                )
            }
        }
        maskedRep.setColor(color, atX: x, y: y)
    }
}

guard let maskedCG = maskedRep.cgImage else {
    fputs("Could not build the masked icon\n", stderr)
    exit(1)
}
let maskedImage = NSImage(cgImage: maskedCG, size: NSSize(width: width, height: height))

// Native macOS grid: the paper square occupies ~83% of the canvas. The original
// square is ~80.4%, so nudge it up slightly while keeping the shadow room.
let outputRep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: width,
    pixelsHigh: height,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
outputRep.size = NSSize(width: width, height: height)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: outputRep)
NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()

let scale: CGFloat = 1.035
let drawSize = CGFloat(width) * scale
let drawRect = NSRect(
    x: (CGFloat(width) - drawSize) / 2,
    y: (CGFloat(height) - drawSize) / 2,
    width: drawSize,
    height: drawSize
)

// A single tight, downward contact shadow. No ambient halo: on a warm paper
// background a broad shadow reads as a gray border around the whole icon.
let contact = NSShadow()
contact.shadowOffset = NSSize(width: 0, height: -4)
contact.shadowBlurRadius = 9
contact.shadowColor = NSColor.black.withAlphaComponent(0.11)
contact.set()
maskedImage.draw(in: drawRect)

NSGraphicsContext.restoreGraphicsState()

guard let png = outputRep.representation(using: .png, properties: [:]) else {
    fputs("Could not encode PNG\n", stderr)
    exit(1)
}
try! png.write(to: URL(fileURLWithPath: outputPath))
print("Wrote \(outputPath) (\(width)x\(height))")
