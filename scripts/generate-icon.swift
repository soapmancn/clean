#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputICNS.deletingLastPathComponent(), withIntermediateDirectories: true)

func addSparklePath(to ctx: CGContext, center: CGPoint, radius: CGFloat, innerRatio: CGFloat = 0.22) {
    let inner = radius * innerRatio
    let top = CGPoint(x: center.x, y: center.y + radius)
    let right = CGPoint(x: center.x + radius, y: center.y)
    let bottom = CGPoint(x: center.x, y: center.y - radius)
    let left = CGPoint(x: center.x - radius, y: center.y)

    let tr = CGPoint(x: center.x + inner, y: center.y + inner)
    let br = CGPoint(x: center.x + inner, y: center.y - inner)
    let bl = CGPoint(x: center.x - inner, y: center.y - inner)
    let tl = CGPoint(x: center.x - inner, y: center.y + inner)

    ctx.beginPath()
    ctx.move(to: top)
    ctx.addQuadCurve(to: right, control: tr)
    ctx.addQuadCurve(to: bottom, control: br)
    ctx.addQuadCurve(to: left, control: bl)
    ctx.addQuadCurve(to: top, control: tl)
    ctx.closePath()
}

func renderIconPNG(size: Int) -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Unable to create CGContext")
    }

    let fSize = CGFloat(size)
    let rect = CGRect(x: 0, y: 0, width: fSize, height: fSize)
    let inset = fSize * 0.08
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let cornerRadius = fSize * 0.21

    // Clean pure white macOS squircle backdrop (matching ChatGPT / DeepSeek style)
    let path = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let bgColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.955, green: 0.960, blue: 0.970, alpha: 1.0)
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.midX, y: cardRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Crisp subtle hairline border
    ctx.setStrokeColor(CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.08))
    ctx.setLineWidth(max(1, fSize * 0.01))
    ctx.addPath(path)
    ctx.strokePath()

    // Subtle soft shadow + deep charcoal-black 3-star "sparkles" cluster
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -max(1, fSize * 0.012)),
        blur: max(1, fSize * 0.025),
        color: CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.12)
    )
    ctx.setFillColor(CGColor(red: 0.067, green: 0.075, blue: 0.090, alpha: 1.0)) // #111317

    addSparklePath(to: ctx, center: CGPoint(x: fSize * 0.43, y: fSize * 0.48), radius: fSize * 0.24, innerRatio: 0.20)
    ctx.fillPath()

    addSparklePath(to: ctx, center: CGPoint(x: fSize * 0.69, y: fSize * 0.67), radius: fSize * 0.115, innerRatio: 0.22)
    ctx.fillPath()

    addSparklePath(to: ctx, center: CGPoint(x: fSize * 0.68, y: fSize * 0.34), radius: fSize * 0.078, innerRatio: 0.23)
    ctx.fillPath()
    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else {
        fatalError("Unable to create CGImage")
    }
    let outData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(outData, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Unable to create CGImageDestination")
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    CGImageDestinationFinalize(dest)
    return outData as Data
}

let icnsEntries: [(type: String, px: Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var chunks = Data()
for entry in icnsEntries {
    let png = renderIconPNG(size: entry.px)
    let typeBytes = Array(entry.type.utf8)
    precondition(typeBytes.count == 4)
    chunks.append(contentsOf: typeBytes)
    var chunkLen = UInt32(8 + png.count).bigEndian
    withUnsafeBytes(of: &chunkLen) { chunks.append(contentsOf: $0) }
    chunks.append(png)
}

var icnsData = Data("icns".utf8)
var totalLen = UInt32(8 + chunks.count).bigEndian
withUnsafeBytes(of: &totalLen) { icnsData.append(contentsOf: $0) }
icnsData.append(chunks)

try icnsData.write(to: outputICNS)
print("Generated ICNS at \(outputICNS.path) (\(icnsData.count) bytes)")
