#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let outputICNS = rootDir.appendingPathComponent("Config/AppIcon.icns")

func renderIconPNGData(size: Int) throws -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }

    // macOS Big Sur+ squircle canvas margins (~9.5% padding)
    let inset = s * 0.095
    let bodyRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = bodyRect.width * 0.225
    let squircle = CGPath(roundedRect: bodyRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.02),
        blur: s * 0.035,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.22)
    )
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Silver-white Style A background gradient
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let gradColors = [
        CGColor(red: 0.99, green: 0.99, blue: 1.00, alpha: 1.0),
        CGColor(red: 0.91, green: 0.92, blue: 0.95, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: s / 2, y: bodyRect.maxY),
            end: CGPoint(x: s / 2, y: bodyRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Inner hairline border
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(red: 0.80, green: 0.82, blue: 0.87, alpha: 0.95))
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // Sunburst ring segments in Apple Storage palette
    let center = CGPoint(x: s / 2, y: s / 2)
    let outerR = bodyRect.width * 0.36
    let innerR = bodyRect.width * 0.175
    let slices: [(startDeg: CGFloat, spanDeg: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat)] = [
        (90, -125, 0.290, 0.565, 0.886),   // Soft Sky Blue
        (-35, -75, 0.220, 0.698, 0.675),   // Teal
        (-110, -68, 0.949, 0.545, 0.314),  // Coral
        (-178, -52, 0.557, 0.486, 0.765),  // Lavender
        (-230, -40, 0.902, 0.706, 0.133)   // Warm Amber
    ]

    for slice in slices {
        let gapDeg: CGFloat = 2.6
        let a1 = (slice.startDeg - gapDeg / 2) * .pi / 180
        let a2 = (slice.startDeg + slice.spanDeg + gapDeg / 2) * .pi / 180
        let path = CGMutablePath()
        path.addArc(center: center, radius: outerR, startAngle: a1, endAngle: a2, clockwise: true)
        path.addArc(center: center, radius: innerR, startAngle: a2, endAngle: a1, clockwise: false)
        path.closeSubpath()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: slice.r, green: slice.g, blue: slice.b, alpha: 1.0))
        ctx.fillPath()
    }

    // Center optical lens disc
    let lensR = innerR * 0.80
    let lensRect = CGRect(x: center.x - lensR, y: center.y - lensR, width: lensR * 2, height: lensR * 2)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    ctx.fillEllipse(in: lensRect)
    ctx.setStrokeColor(CGColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 0.9))
    ctx.setLineWidth(max(1.0, s * 0.022))
    ctx.strokeEllipse(in: lensRect)

    let outData = NSMutableData()
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithData(outData, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "IconGen", code: 3)
    }
    return outData as Data
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

// Standard macOS PNG-backed ICNS chunks
let iconChunks: [(osType: String, px: Int)] = [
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

var body = Data()
for entry in iconChunks {
    let png = try renderIconPNGData(size: entry.px)
    let typeBytes = Array(entry.osType.utf8)
    precondition(typeBytes.count == 4)
    body.append(contentsOf: typeBytes)
    appendUInt32BE(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: Array("icns".utf8))
appendUInt32BE(&icns, UInt32(8 + body.count))
icns.append(body)

try icns.write(to: outputICNS, options: .atomic)
print("Generated \(outputICNS.path) (\(icns.count) bytes)")
