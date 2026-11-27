#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]

let icnsChunks: [(Int, String)] = [
    (32, "ic11"),   // 16x16@2x
    (64, "ic12"),   // 32x32@2x
    (128, "ic07"),  // 128x128
    (256, "ic13"),  // 128x128@2x
    (256, "ic08"),  // 256x256
    (512, "ic14"),  // 256x256@2x
    (512, "ic09"),  // 512x512
    (1024, "ic10")  // 512x512@2x
]

func renderPNG(pixelSize: Int) -> Data? {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let size = CGFloat(pixelSize)
    let nsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsContext
    defer { NSGraphicsContext.restoreGraphicsState() }

    let inset = size * 0.08
    let rect = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let corner = rect.width * 0.22
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.11, green: 0.44, blue: 0.94, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.05, green: 0.26, blue: 0.68, alpha: 1.0)
    )
    gradient?.draw(in: bgPath, angle: -60)

    if let symbol = NSImage(systemSymbolName: "envelope.badge.shield.half.filled", accessibilityDescription: nil) {
        let config = NSImage.SymbolConfiguration(pointSize: size * 0.46, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let configured = symbol.withSymbolConfiguration(config) ?? symbol
        let symRect = NSRect(
            x: (size - size * 0.54) / 2,
            y: (size - size * 0.54) / 2,
            width: size * 0.54,
            height: size * 0.54
        )
        configured.draw(in: symRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    guard let image = ctx.makeImage() else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return data as Data
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var big = value.bigEndian
    withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
}

var body = Data()
var cachedPNGs: [Int: Data] = [:]

for (px, tag) in icnsChunks {
    let pngData: Data
    if let existing = cachedPNGs[px] {
        pngData = existing
    } else if let rendered = renderPNG(pixelSize: px) {
        cachedPNGs[px] = rendered
        pngData = rendered
    } else {
        fputs("Failed to render icon at \(px)px\n", stderr)
        exit(1)
    }

    guard tag.utf8.count == 4 else { exit(1) }
    body.append(contentsOf: tag.utf8)
    appendUInt32BE(UInt32(8 + pngData.count), to: &body)
    body.append(pngData)
}

var icns = Data("icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputPath))
