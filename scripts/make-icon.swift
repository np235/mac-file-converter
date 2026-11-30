// Draws the app icon into the asset catalogue. Run: swift scripts/make-icon.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let catalogue = URL(fileURLWithPath: "Sources/Converter/Assets.xcassets")
let iconSet = catalogue.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, 1])!
}
let white = colour(1, 1, 1)

/// Everything is drawn on a 1024 point canvas and scaled to each size.
func draw(pixels: Int) -> CGImage {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    // Rounded square background.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 185, cornerHeight: 185, transform: nil)
    context.saveGState()
    context.addPath(tile)
    context.clip()
    let gradient = CGGradient(colorsSpace: space,
                              colors: [colour(0.27, 0.64, 1.0), colour(0.31, 0.27, 0.82)] as CFArray,
                              locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 924),
                               end: CGPoint(x: 924, y: 100), options: [])
    context.restoreGState()

    // Two arrows chasing each other round a circle.
    let centre = CGPoint(x: 512, y: 512)
    let radius: CGFloat = 268
    context.setStrokeColor(white)
    context.setFillColor(white)
    context.setLineWidth(62)
    context.setLineCap(.round)
    for turn in [CGFloat(0), .pi] {
        let start = turn + .pi * 0.14
        let end = turn + .pi * 0.80
        context.addArc(center: centre, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        context.strokePath()

        // Arrow head at the end of the arc, pointing along the circle.
        let tipBase = CGPoint(x: centre.x + radius * cos(end), y: centre.y + radius * sin(end))
        let along = CGPoint(x: -sin(end), y: cos(end))
        let out = CGPoint(x: cos(end), y: sin(end))
        context.move(to: CGPoint(x: tipBase.x + along.x * 128, y: tipBase.y + along.y * 128))
        context.addLine(to: CGPoint(x: tipBase.x + out.x * 88, y: tipBase.y + out.y * 88))
        context.addLine(to: CGPoint(x: tipBase.x - out.x * 88, y: tipBase.y - out.y * 88))
        context.closePath()
        context.fillPath()
    }

    // A page with a folded corner in the middle.
    context.move(to: CGPoint(x: 410, y: 380))
    context.addLine(to: CGPoint(x: 614, y: 380))
    context.addLine(to: CGPoint(x: 614, y: 576))
    context.addLine(to: CGPoint(x: 546, y: 644))
    context.addLine(to: CGPoint(x: 410, y: 644))
    context.closePath()
    context.fillPath()
    context.setFillColor(colour(0.72, 0.80, 0.98))
    context.move(to: CGPoint(x: 546, y: 644))
    context.addLine(to: CGPoint(x: 546, y: 576))
    context.addLine(to: CGPoint(x: 614, y: 576))
    context.closePath()
    context.fillPath()

    return context.makeImage()!
}

var entries: [String] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)@\(scale)x.png"
        let file = iconSet.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(
            file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, draw(pixels: points * scale), nil)
        precondition(CGImageDestinationFinalize(destination), "could not write \(name)")
        entries.append("""
            { "filename" : "\(name)", "idiom" : "mac", "scale" : "\(scale)x", "size" : "\(points)x\(points)" }
        """)
    }
}
let info = "\"info\" : { \"author\" : \"xcode\", \"version\" : 1 }"
try "{\n  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ],\n  \(info)\n}\n"
    .write(to: iconSet.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
try "{\n  \(info)\n}\n"
    .write(to: catalogue.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Icon written to \(iconSet.path)")
