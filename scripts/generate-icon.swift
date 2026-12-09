#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate-icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let specs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func renderIcon(pixels: Int) -> CGImage? {
    let size = CGFloat(pixels)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    // Background rounded square (macOS squircle approximation)
    let inset = size * 0.06
    let rect = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let radius = size * 0.22
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let gradColors = [
        CGColor(red: 0.09, green: 0.14, blue: 0.27, alpha: 1.0),
        CGColor(red: 0.15, green: 0.28, blue: 0.56, alpha: 1.0),
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: size, y: size),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle border highlight
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1.0, size * 0.014))
    ctx.strokePath()
    ctx.restoreGState()

    // Shield silhouette (CGContext origin is bottom-left)
    let shield = CGMutablePath()
    shield.move(to: CGPoint(x: size * 0.50, y: size * 0.80))
    shield.addLine(to: CGPoint(x: size * 0.74, y: size * 0.70))
    shield.addLine(to: CGPoint(x: size * 0.72, y: size * 0.44))
    shield.addCurve(
        to: CGPoint(x: size * 0.50, y: size * 0.20),
        control1: CGPoint(x: size * 0.70, y: size * 0.30),
        control2: CGPoint(x: size * 0.58, y: size * 0.23)
    )
    shield.addCurve(
        to: CGPoint(x: size * 0.28, y: size * 0.44),
        control1: CGPoint(x: size * 0.42, y: size * 0.23),
        control2: CGPoint(x: size * 0.30, y: size * 0.30)
    )
    shield.addLine(to: CGPoint(x: size * 0.26, y: size * 0.70))
    shield.closeSubpath()

    ctx.saveGState()
    ctx.addPath(shield)
    ctx.setFillColor(CGColor(red: 0.22, green: 0.76, blue: 0.58, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Checkmark inside shield
    let check = CGMutablePath()
    check.move(to: CGPoint(x: size * 0.39, y: size * 0.50))
    check.addLine(to: CGPoint(x: size * 0.47, y: size * 0.41))
    check.addLine(to: CGPoint(x: size * 0.62, y: size * 0.59))

    ctx.saveGState()
    ctx.addPath(check)
    ctx.setStrokeColor(CGColor(red: 0.06, green: 0.12, blue: 0.22, alpha: 1.0))
    ctx.setLineWidth(max(1.5, size * 0.065))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()
}

for spec in specs {
    guard let image = renderIcon(pixels: spec.pixels) else {
        fputs("Failed to render \(spec.name)\n", stderr)
        exit(1)
    }
    let fileURL = outputDir.appendingPathComponent(spec.name)
    guard let dest = CGImageDestinationCreateWithURL(
        fileURL as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        fputs("Failed to create image destination for \(spec.name)\n", stderr)
        exit(1)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        fputs("Failed to write \(spec.name)\n", stderr)
        exit(1)
    }
}
