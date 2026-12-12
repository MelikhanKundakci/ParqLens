#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

private let masterSize: CGFloat = 1024
private let outputDirectory: URL = {
    if CommandLine.arguments.count > 1 {
        return URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("ParqLensApp/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
}()

private func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

private func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

private func drawIcon(in context: CGContext, size: CGFloat) {
    let scale = size / masterSize
    context.saveGState()
    context.scaleBy(x: scale, y: scale)
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)

    let outer = CGRect(x: 32, y: 32, width: 960, height: 960)
    let squircle = roundedRectPath(outer, radius: 224)

    // Base fill (no baked shadow; macOS supplies the Dock/Finder shadow).
    context.addPath(squircle)
    context.setFillColor(color(0x101326))
    context.fillPath()

    // Base gradient: dark slate → indigo.
    context.saveGState()
    context.addPath(squircle)
    context.clip()
    let background = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0x0B1020), color(0x171B3A), color(0x2A2676)] as CFArray,
        locations: [0, 0.56, 1]
    )!
    context.drawLinearGradient(
        background,
        start: CGPoint(x: 180, y: 930),
        end: CGPoint(x: 860, y: 120),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Soft upper glow.
    let glow = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0x8B5CF6, alpha: 0.34), color(0x8B5CF6, alpha: 0)] as CFArray,
        locations: [0, 1]
    )!
    context.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: 520, y: 640),
        startRadius: 10,
        endCenter: CGPoint(x: 520, y: 640),
        endRadius: 520,
        options: []
    )

    // Tabular grid.
    context.setLineWidth(2.5)
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.095))
    let gridRect = CGRect(x: 182, y: 212, width: 660, height: 480)
    let columns = 6
    let rows = 5
    for index in 0...columns {
        let x = gridRect.minX + gridRect.width * CGFloat(index) / CGFloat(columns)
        context.move(to: CGPoint(x: x, y: gridRect.minY))
        context.addLine(to: CGPoint(x: x, y: gridRect.maxY))
    }
    for index in 0...rows {
        let y = gridRect.minY + gridRect.height * CGFloat(index) / CGFloat(rows)
        context.move(to: CGPoint(x: gridRect.minX, y: y))
        context.addLine(to: CGPoint(x: gridRect.maxX, y: y))
    }
    context.strokePath()

    // Header row emphasis.
    context.setLineWidth(5)
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.14))
    let headerY = gridRect.maxY - gridRect.height / CGFloat(rows)
    context.move(to: CGPoint(x: gridRect.minX, y: headerY))
    context.addLine(to: CGPoint(x: gridRect.maxX, y: headerY))
    context.strokePath()

    // Glowing prism / lens.
    let prism = CGMutablePath()
    prism.move(to: CGPoint(x: 512, y: 742))
    prism.addLine(to: CGPoint(x: 350, y: 512))
    prism.addLine(to: CGPoint(x: 512, y: 282))
    prism.addLine(to: CGPoint(x: 674, y: 512))
    prism.closeSubpath()

    context.saveGState()
    context.setShadow(offset: .zero, blur: 42, color: color(0x67E8F9, alpha: 0.55))
    context.addPath(prism)
    context.setFillColor(color(0x67E8F9, alpha: 0.16))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(prism)
    context.clip()
    let prismGradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0x67E8F9, alpha: 0.95), color(0x818CF8, alpha: 0.92), color(0xA855F7, alpha: 0.88)] as CFArray,
        locations: [0, 0.52, 1]
    )!
    context.drawLinearGradient(
        prismGradient,
        start: CGPoint(x: 390, y: 680),
        end: CGPoint(x: 650, y: 330),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    // Prism edge + specular facet.
    context.addPath(prism)
    context.setLineWidth(6)
    context.setStrokeColor(color(0xE0F2FE, alpha: 0.62))
    context.strokePath()

    let facet = CGMutablePath()
    facet.move(to: CGPoint(x: 512, y: 700))
    facet.addLine(to: CGPoint(x: 512, y: 420))
    facet.addLine(to: CGPoint(x: 628, y: 512))
    facet.closeSubpath()
    context.addPath(facet)
    context.setFillColor(color(0xFFFFFF, alpha: 0.19))
    context.fillPath()

    // Lens rim suggestion.
    context.setLineWidth(7)
    context.setStrokeColor(color(0xA5F3FC, alpha: 0.20))
    context.strokeEllipse(in: CGRect(x: 268, y: 268, width: 488, height: 488))

    // Inner bevel.
    context.addPath(roundedRectPath(outer.insetBy(dx: 4, dy: 4), radius: 220))
    context.setLineWidth(5)
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.10))
    context.strokePath()

    context.restoreGState()
}

private func pngData(size: Int) -> Data? {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }
    context.clear(CGRect(x: 0, y: 0, width: size, height: size))
    drawIcon(in: context, size: CGFloat(size))
    guard let image = context.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: size, height: size)
    return rep.representation(using: .png, properties: [:])
}

private struct IconVariant {
    let filename: String
    let size: Int
}

private let variants: [IconVariant] = [
    IconVariant(filename: "icon_16x16.png", size: 16),
    IconVariant(filename: "icon_16x16@2x.png", size: 32),
    IconVariant(filename: "icon_32x32.png", size: 32),
    IconVariant(filename: "icon_32x32@2x.png", size: 64),
    IconVariant(filename: "icon_128x128.png", size: 128),
    IconVariant(filename: "icon_128x128@2x.png", size: 256),
    IconVariant(filename: "icon_256x256.png", size: 256),
    IconVariant(filename: "icon_256x256@2x.png", size: 512),
    IconVariant(filename: "icon_512x512.png", size: 512),
    IconVariant(filename: "icon_512x512@2x.png", size: 1024),
]

try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
for variant in variants {
    guard let data = pngData(size: variant.size) else {
        fatalError("Could not render \(variant.filename)")
    }
    try data.write(to: outputDirectory.appendingPathComponent(variant.filename))
    print("wrote \(variant.filename) (\(variant.size)px)")
}

let contents: [String: Any] = [
    "images": [
        ["filename": "icon_16x16.png", "idiom": "mac", "scale": "1x", "size": "16x16"],
        ["filename": "icon_16x16@2x.png", "idiom": "mac", "scale": "2x", "size": "16x16"],
        ["filename": "icon_32x32.png", "idiom": "mac", "scale": "1x", "size": "32x32"],
        ["filename": "icon_32x32@2x.png", "idiom": "mac", "scale": "2x", "size": "32x32"],
        ["filename": "icon_128x128.png", "idiom": "mac", "scale": "1x", "size": "128x128"],
        ["filename": "icon_128x128@2x.png", "idiom": "mac", "scale": "2x", "size": "128x128"],
        ["filename": "icon_256x256.png", "idiom": "mac", "scale": "1x", "size": "256x256"],
        ["filename": "icon_256x256@2x.png", "idiom": "mac", "scale": "2x", "size": "256x256"],
        ["filename": "icon_512x512.png", "idiom": "mac", "scale": "1x", "size": "512x512"],
        ["filename": "icon_512x512@2x.png", "idiom": "mac", "scale": "2x", "size": "512x512"],
    ],
    "info": ["author": "xcode", "version": 1],
]
let contentsData = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try contentsData.write(to: outputDirectory.appendingPathComponent("Contents.json"))

let catalogContents: [String: Any] = ["info": ["author": "xcode", "version": 1]]
let catalogData = try JSONSerialization.data(withJSONObject: catalogContents, options: [.prettyPrinted, .sortedKeys])
try catalogData.write(
    to: outputDirectory.deletingLastPathComponent().appendingPathComponent("Contents.json")
)
print("Wrote AppIcon.appiconset")
