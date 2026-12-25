#!/usr/bin/env swift
// Renders the app icon into an .icns file.
import AppKit

func makeBitmap(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    return rep
}

func drawIcon(size: Int) -> NSBitmapImageRep {
    let rep = makeBitmap(size: size)
    NSGraphicsContext.saveGraphicsState()
    guard let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return rep }
    NSGraphicsContext.current = graphics
    let cg = graphics.cgContext
    cg.clear(CGRect(x: 0, y: 0, width: size, height: size))
    cg.scaleBy(x: CGFloat(size) / 1024.0, y: CGFloat(size) / 1024.0)

    let space = CGColorSpaceCreateDeviceRGB()
    let plate = CGRect(x: 92, y: 92, width: 840, height: 840)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 188, cornerHeight: 188, transform: nil)
    cg.addPath(platePath)
    cg.clip()

    // Deep blue -> cyan gradient
    let bgColors = [
        NSColor(calibratedRed: 0.04, green: 0.10, blue: 0.22, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.05, green: 0.30, blue: 0.54, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.13, green: 0.68, blue: 0.82, alpha: 1).cgColor,
    ]
    if let gradient = CGGradient(colorsSpace: space, colors: bgColors as CFArray, locations: [0, 0.55, 1]) {
        cg.drawLinearGradient(gradient,
                              start: CGPoint(x: 160, y: 900),
                              end: CGPoint(x: 860, y: 130),
                              options: [])
    }

    // Soft highlight
    let glowColors = [
        NSColor(white: 1, alpha: 0.20).cgColor,
        NSColor(white: 1, alpha: 0.0).cgColor,
    ]
    if let glow = CGGradient(colorsSpace: space, colors: glowColors as CFArray, locations: [0, 1]) {
        cg.drawRadialGradient(glow,
                              startCenter: CGPoint(x: 360, y: 800), startRadius: 0,
                              endCenter: CGPoint(x: 360, y: 800), endRadius: 560,
                              options: [])
    }

    // Fan symbol
    let symbolConfig = NSImage.SymbolConfiguration(pointSize: 520, weight: .medium)
    if let base = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(symbolConfig) {
        let palette = NSImage.SymbolConfiguration(paletteColors: [NSColor.white])
        let whiteSymbol = base.withSymbolConfiguration(palette) ?? base
        let s = whiteSymbol.size
        let scale = min(600 / max(s.width, 1), 600 / max(s.height, 1))
        let w = s.width * scale
        let h = s.height * scale
        let rect = CGRect(x: 512 - w / 2, y: 502 - h / 2, width: w, height: h)
        whiteSymbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0,
                         respectFlipped: false,
                         hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    // Inner rim
    cg.resetClip()
    cg.addPath(platePath)
    cg.clip()
    cg.setStrokeColor(NSColor(white: 1, alpha: 0.22).cgColor)
    cg.setLineWidth(16)
    cg.addPath(CGPath(roundedRect: plate.insetBy(dx: 14, dy: 14), cornerWidth: 174, cornerHeight: 174, transform: nil))
    cg.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
let fileManager = FileManager.default
let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dannyfantom-icon-\(UUID().uuidString)")
let iconset = tmpDir.appendingPathComponent("AppIcon.iconset")
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: tmpDir) }

let entries: [(Int, String)] = [
    (16, "icon_16x16"),
    (32, "icon_16x16@2x"),
    (32, "icon_32x32"),
    (64, "icon_32x32@2x"),
    (128, "icon_128x128"),
    (256, "icon_128x128@2x"),
    (256, "icon_256x256"),
    (512, "icon_256x256@2x"),
    (512, "icon_512x512"),
    (1024, "icon_512x512@2x"),
]

for (size, name) in entries {
    let rep = drawIcon(size: size)
    guard let data = rep.representation(using: .png, properties: [:]) else { continue }
    try data.write(to: iconset.appendingPathComponent("\(name).png"))
}

if outputPath.hasSuffix(".png") {
    let rep = drawIcon(size: 1024)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outputPath))
} else {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconset.path, "-o", outputPath]
    try process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        fputs("iconutil failed\n", stderr)
        exit(1)
    }
    print("Wrote \(outputPath)")
}
