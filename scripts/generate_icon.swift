#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-png-path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let size = 1024
let width = size
let height = size

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

let canvas = CGRect(x: 0, y: 0, width: width, height: height)
context.clear(canvas)

// macOS icon squircle inset (~80px padding around 1024 canvas)
let inset: CGFloat = 76
let iconRect = canvas.insetBy(dx: inset, dy: inset)
let cornerRadius: CGFloat = 196
let squirclePath = CGPath(
    roundedRect: iconRect,
    cornerWidth: cornerRadius,
    cornerHeight: cornerRadius,
    transform: nil
)

// Subtle drop shadow
context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: -18),
    blur: 32,
    color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28)
)
context.addPath(squirclePath)
context.setFillColor(CGColor(red: 0.04, green: 0.25, blue: 0.72, alpha: 1))
context.fillPath()
context.restoreGState()

// Clip to squircle and draw vibrant gradient
context.saveGState()
context.addPath(squirclePath)
context.clip()

let gradientColors = [
    CGColor(red: 0.03, green: 0.44, blue: 0.98, alpha: 1.0),
    CGColor(red: 0.07, green: 0.26, blue: 0.78, alpha: 1.0),
    CGColor(red: 0.05, green: 0.14, blue: 0.45, alpha: 1.0)
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: [0.0, 0.55, 1.0]) {
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: iconRect.minX, y: iconRect.maxY),
        end: CGPoint(x: iconRect.maxX, y: iconRect.minY),
        options: []
    )
}

// Soft radial glow in top-left
let glowColors = [
    CGColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 0.35),
    CGColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 0.0)
] as CFArray
if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    context.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: iconRect.minX + 200, y: iconRect.maxY - 180),
        startRadius: 20,
        endCenter: CGPoint(x: iconRect.minX + 200, y: iconRect.maxY - 180),
        endRadius: 520,
        options: []
    )
}

// Secondary chat bubble (background right-top, translucent cyan-white)
let backBubbleRect = CGRect(x: 410, y: 400, width: 390, height: 295)
let backBubble = CGPath(
    roundedRect: backBubbleRect,
    cornerWidth: 96,
    cornerHeight: 96,
    transform: nil
)
context.setFillColor(CGColor(red: 0.55, green: 0.88, blue: 1.0, alpha: 0.38))
context.addPath(backBubble)
context.fillPath()

// Tail for back bubble
let backTail = CGMutablePath()
backTail.move(to: CGPoint(x: 720, y: 425))
backTail.addLine(to: CGPoint(x: 790, y: 365))
backTail.addLine(to: CGPoint(x: 660, y: 408))
backTail.closeSubpath()
context.addPath(backTail)
context.fillPath()

// Primary foreground chat bubble (crisp white)
context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: -12),
    blur: 24,
    color: CGColor(red: 0.02, green: 0.08, blue: 0.25, alpha: 0.32)
)
let frontBubbleRect = CGRect(x: 225, y: 295, width: 470, height: 345)
let frontBubble = CGPath(
    roundedRect: frontBubbleRect,
    cornerWidth: 112,
    cornerHeight: 112,
    transform: nil
)
context.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.98))
context.addPath(frontBubble)
context.fillPath()

let frontTail = CGMutablePath()
frontTail.move(to: CGPoint(x: 310, y: 325))
frontTail.addLine(to: CGPoint(x: 245, y: 235))
frontTail.addLine(to: CGPoint(x: 385, y: 300))
frontTail.closeSubpath()
context.addPath(frontTail)
context.fillPath()
context.restoreGState()

// Three channel dots inside the primary bubble (blue, indigo, orange)
let dotColors: [CGColor] = [
    CGColor(red: 0.00, green: 0.41, blue: 1.00, alpha: 1.0),
    CGColor(red: 0.35, green: 0.36, blue: 0.90, alpha: 1.0),
    CGColor(red: 1.00, green: 0.42, blue: 0.17, alpha: 1.0)
]
let dotRadius: CGFloat = 34
let dotY = frontBubbleRect.midY
let dotXs: [CGFloat] = [
    frontBubbleRect.midX - 110,
    frontBubbleRect.midX,
    frontBubbleRect.midX + 110
]
for (idx, dotX) in dotXs.enumerated() {
    let rect = CGRect(
        x: dotX - dotRadius,
        y: dotY - dotRadius,
        width: dotRadius * 2,
        height: dotRadius * 2
    )
    context.setFillColor(dotColors[idx])
    context.fillEllipse(in: rect)
}

// Subtle inner rim highlight
context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
context.setLineWidth(6)
context.addPath(squirclePath)
context.strokePath()
context.restoreGState()

guard let cgImage = context.makeImage() else {
    fputs("Failed to render CGImage\n", stderr)
    exit(1)
}

let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try pngData.write(to: outputURL, options: .atomic)
print("Generated icon PNG at \(outputURL.path)")
