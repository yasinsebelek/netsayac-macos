#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let sizes: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    // macOS App Icon Squircle Canvas
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()

    // Deep blue -> indigo -> teal gradient
    let colors = [
        NSColor(calibratedRed: 0.09, green: 0.34, blue: 0.88, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.62, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.05, green: 0.56, blue: 0.68, alpha: 1.0).cgColor
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.55, 1.0]
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }
    cg.restoreGState()

    // Subtle glossy rim
    cg.saveGState()
    cg.addPath(bgPath)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    cg.setLineWidth(max(1.0, s * 0.014))
    cg.strokePath()
    cg.restoreGState()

    // Gauge Ring Arc (240 degrees)
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let radius = s * 0.29
    let ringWidth = max(2.0, s * 0.068)

    cg.saveGState()
    cg.setLineCap(.round)
    cg.setLineWidth(ringWidth)

    // Background track arc
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    cg.addArc(center: center, radius: radius, startAngle: .pi * 1.18, endAngle: -.pi * 0.18, clockwise: true)
    cg.strokePath()

    // Active progress arc (bright cyan-white)
    cg.setStrokeColor(NSColor(calibratedRed: 0.45, green: 0.95, blue: 0.98, alpha: 1.0).cgColor)
    cg.addArc(center: center, radius: radius, startAngle: .pi * 1.18, endAngle: .pi * 0.22, clockwise: true)
    cg.strokePath()
    cg.restoreGState()

    // Bidirectional Download / Upload Arrows in center
    let arrowStroke = max(1.5, s * 0.048)
    cg.saveGState()
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.setLineWidth(arrowStroke)

    // Left arrow: Down (Download - crisp white)
    let dx = s * 0.085
    let topY = s * 0.60
    let botY = s * 0.37
    let head = s * 0.07

    cg.setStrokeColor(NSColor.white.cgColor)
    cg.move(to: CGPoint(x: center.x - dx, y: topY))
    cg.addLine(to: CGPoint(x: center.x - dx, y: botY))
    cg.move(to: CGPoint(x: center.x - dx - head, y: botY + head))
    cg.addLine(to: CGPoint(x: center.x - dx, y: botY))
    cg.addLine(to: CGPoint(x: center.x - dx + head, y: botY + head))
    cg.strokePath()

    // Right arrow: Up (Upload - mint green)
    cg.setStrokeColor(NSColor(calibratedRed: 0.42, green: 0.96, blue: 0.64, alpha: 1.0).cgColor)
    cg.move(to: CGPoint(x: center.x + dx, y: botY))
    cg.addLine(to: CGPoint(x: center.x + dx, y: topY))
    cg.move(to: CGPoint(x: center.x + dx - head, y: topY - head))
    cg.addLine(to: CGPoint(x: center.x + dx, y: topY))
    cg.addLine(to: CGPoint(x: center.x + dx + head, y: topY - head))
    cg.strokePath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for entry in sizes {
    guard let png = renderIcon(size: entry.px) else {
        fputs("Failed to render \(entry.name)\n", stderr)
        exit(1)
    }
    try png.write(to: outputDir.appendingPathComponent(entry.name))
}
