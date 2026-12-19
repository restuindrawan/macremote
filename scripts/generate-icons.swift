#!/usr/bin/env swift
// Generates the MacRemote app icons for iOS and macOS.
// Usage: swift scripts/generate-icons.swift

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iosIconSet = root.appendingPathComponent("apps/MacRemote-iOS/Resources/Assets.xcassets/AppIcon.appiconset")
let macIconSet = root.appendingPathComponent("apps/MacRemote-macOS/Resources/Assets.xcassets/AppIcon.appiconset")

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
}

/// Draws the remote artwork filling `rect`.
func drawArtwork(in context: CGContext, rect: CGRect) {
    let size = rect.width

    // Background gradient.
    let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0.42, 0.40, 1.00), color(0.20, 0.15, 0.62), color(0.07, 0.06, 0.22)] as CFArray,
        locations: [0, 0.55, 1]
    )!
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )

    // Soft highlight.
    let glow = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(1, 1, 1, 0.28), color(1, 1, 1, 0)] as CFArray,
        locations: [0, 1]
    )!
    context.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: rect.minX + size * 0.3, y: rect.minY + size * 0.78),
        startRadius: 0,
        endCenter: CGPoint(x: rect.minX + size * 0.3, y: rect.minY + size * 0.78),
        endRadius: size * 0.7,
        options: []
    )

    let center = CGPoint(x: rect.midX, y: rect.midY)
    let ringRadius = size * 0.31

    // Glass ring.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.04, color: color(0, 0, 0, 0.35))
    context.addEllipse(in: CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
    context.setFillColor(color(1, 1, 1, 0.16))
    context.fillPath()
    context.restoreGState()

    context.addEllipse(in: CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
    context.setStrokeColor(color(1, 1, 1, 0.55))
    context.setLineWidth(size * 0.012)
    context.strokePath()

    // Chevrons.
    context.setStrokeColor(color(1, 1, 1, 0.95))
    context.setLineWidth(size * 0.028)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    let chevronDistance = ringRadius * 0.72
    let chevronSize = size * 0.045
    for angle in stride(from: 0.0, to: 360.0, by: 90.0) {
        let radians = angle * .pi / 180
        let tip = CGPoint(x: center.x + cos(radians) * (chevronDistance + chevronSize * 0.5),
                          y: center.y + sin(radians) * (chevronDistance + chevronSize * 0.5))
        let back = CGPoint(x: center.x + cos(radians) * (chevronDistance - chevronSize * 0.5),
                           y: center.y + sin(radians) * (chevronDistance - chevronSize * 0.5))
        let perpendicular = CGPoint(x: -sin(radians) * chevronSize, y: cos(radians) * chevronSize)
        context.move(to: CGPoint(x: back.x + perpendicular.x, y: back.y + perpendicular.y))
        context.addLine(to: tip)
        context.addLine(to: CGPoint(x: back.x - perpendicular.x, y: back.y - perpendicular.y))
        context.strokePath()
    }

    // Center button.
    let buttonRadius = size * 0.115
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -size * 0.008), blur: size * 0.03, color: color(0, 0, 0, 0.3))
    context.addEllipse(in: CGRect(x: center.x - buttonRadius, y: center.y - buttonRadius, width: buttonRadius * 2, height: buttonRadius * 2))
    context.setFillColor(color(1, 1, 1, 0.97))
    context.fillPath()
    context.restoreGState()
}

func render(pixels: Int, mac: Bool) -> CGImage {
    let context = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let canvas = CGRect(x: 0, y: 0, width: pixels, height: pixels)

    if mac {
        // macOS icon grid: a rounded square inset from the canvas, with a drop shadow.
        let inset = CGFloat(pixels) * 0.1
        let body = canvas.insetBy(dx: inset, dy: inset)
        let radius = body.width * 0.225
        let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -CGFloat(pixels) * 0.01), blur: CGFloat(pixels) * 0.025, color: color(0, 0, 0, 0.4))
        context.addPath(path)
        context.setFillColor(color(0.1, 0.1, 0.2))
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(path)
        context.clip()
        drawArtwork(in: context, rect: body)
        context.restoreGState()
    } else {
        drawArtwork(in: context, rect: canvas)
    }
    return context.makeImage()!
}

func write(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

try FileManager.default.createDirectory(at: iosIconSet, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: macIconSet, withIntermediateDirectories: true)

write(render(pixels: 1024, mac: false), to: iosIconSet.appendingPathComponent("AppIcon.png"))

var macImages: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "AppIcon-\(points)@\(scale)x.png"
        write(render(pixels: points * scale, mac: true), to: macIconSet.appendingPathComponent(name))
        macImages.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}

let iosContents: [String: Any] = [
    "images": [["filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"]],
    "info": ["author": "xcode", "version": 1],
]
let macContents: [String: Any] = [
    "images": macImages,
    "info": ["author": "xcode", "version": 1],
]
try JSONSerialization.data(withJSONObject: iosContents, options: [.prettyPrinted, .sortedKeys])
    .write(to: iosIconSet.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: macContents, options: [.prettyPrinted, .sortedKeys])
    .write(to: macIconSet.appendingPathComponent("Contents.json"))

print("Icons written.")
