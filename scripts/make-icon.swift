#!/usr/bin/env swift
//
// Draws the Stash app icon and assembles Stash.icns.
//
// The icon is generated rather than checked in as art, so it stays editable: every
// shape below is a proportion of the canvas, so each size is rendered natively at
// full resolution instead of being downsampled from one master.
//
//   swift scripts/make-icon.swift            # writes Resources/Stash.icns
//
// Design: a squircle in Stash's indigo, holding a stack of three cards. The stack is
// the history; the notch on the front card is the clipboard clip. Detail is dropped
// deliberately as the canvas shrinks — at 16 pt only the stack survives, which is the
// one shape that has to read in the menu bar.

import AppKit
import CoreGraphics
import Foundation

// MARK: - Palette

let indigoTop = NSColor(srgbRed: 0.42, green: 0.40, blue: 0.92, alpha: 1)
let indigoBottom = NSColor(srgbRed: 0.24, green: 0.16, blue: 0.63, alpha: 1)

// MARK: - Drawing

/// Apple's icon grid: the art occupies the middle ~80% of the canvas, leaving the
/// margin the system expects for shadows and alignment with stock icons.
func drawIcon(size: CGFloat, in context: CGContext) {
    let inset = size * 0.094
    let plate = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let corner = plate.width * 0.2237   // the macOS squircle proportion

    context.saveGState()

    // Plate with its vertical gradient.
    let plateShape = CGPath(roundedRect: plate, cornerWidth: corner, cornerHeight: corner, transform: nil)
    context.addPath(plateShape)
    context.clip()

    let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [indigoTop.cgColor, indigoBottom.cgColor] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: plate.midX, y: plate.maxY),
        end: CGPoint(x: plate.midX, y: plate.minY),
        options: []
    )

    // A soft highlight across the top edge, so the plate reads as a lit surface
    // rather than a flat swatch.
    let highlight = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            NSColor(white: 1, alpha: 0.22).cgColor,
            NSColor(white: 1, alpha: 0).cgColor,
        ] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        highlight,
        start: CGPoint(x: plate.midX, y: plate.maxY),
        end: CGPoint(x: plate.midX, y: plate.midY),
        options: []
    )

    context.restoreGState()

    // MARK: Card stack

    // Proportions are of the plate, not the canvas, so the stack keeps its
    // relationship to the squircle at every size.
    let cardWidth = plate.width * 0.46
    let cardHeight = plate.height * 0.56
    let cardCorner = cardWidth * 0.14

    // The stack steps consistently up and to the right. Fanning the back cards to
    // both sides read as a blur around the front card; a single direction reads as
    // depth. The whole group is shifted the opposite way so it stays optically centred.
    let stepX = plate.width * 0.062
    let stepY = plate.height * 0.052
    let centre = CGPoint(x: plate.midX - stepX * 0.9, y: plate.midY - stepY * 0.9)

    func drawCard(level: CGFloat, scale: CGFloat, alpha: CGFloat) {
        let width = cardWidth * scale
        let height = cardHeight * scale
        let card = CGRect(
            x: centre.x - width / 2 + stepX * level,
            y: centre.y - height / 2 + stepY * level,
            width: width,
            height: height
        )
        context.setFillColor(NSColor(white: 1, alpha: alpha).cgColor)
        context.addPath(CGPath(
            roundedRect: card,
            cornerWidth: cardCorner * scale,
            cornerHeight: cardCorner * scale,
            transform: nil
        ))
        context.fillPath()
    }

    drawCard(level: 2, scale: 0.86, alpha: 0.32)
    drawCard(level: 1, scale: 0.93, alpha: 0.55)
    drawCard(level: 0, scale: 1, alpha: 1)

    // MARK: Clip and text rules — the detail that only survives at larger sizes

    let front = CGRect(
        x: centre.x - cardWidth / 2,
        y: centre.y - cardHeight / 2,
        width: cardWidth,
        height: cardHeight
    )

    guard size >= 64 else { return }

    // The clipboard clip, straddling the top edge of the front card.
    let clipWidth = front.width * 0.42
    let clipHeight = front.height * 0.12
    let clip = CGRect(
        x: front.midX - clipWidth / 2,
        y: front.maxY - clipHeight * 0.5,
        width: clipWidth,
        height: clipHeight
    )
    context.setFillColor(indigoBottom.cgColor)
    context.addPath(CGPath(
        roundedRect: clip,
        cornerWidth: clipHeight * 0.45,
        cornerHeight: clipHeight * 0.45,
        transform: nil
    ))
    context.fillPath()

    guard size >= 128 else { return }

    // Three rules standing in for captured text, as a block centred in the card
    // below the clip.
    let ruleHeight = front.height * 0.052
    let gap = ruleHeight * 1.9
    let widths: [CGFloat] = [0.62, 0.62, 0.40]
    let blockHeight = ruleHeight * CGFloat(widths.count) + gap * CGFloat(widths.count - 1)
    let ruleX = front.minX + front.width * 0.19
    var ruleY = front.midY + blockHeight / 2 - ruleHeight - front.height * 0.045

    for widthFactor in widths {
        let rule = CGRect(x: ruleX, y: ruleY, width: front.width * widthFactor, height: ruleHeight)
        context.setFillColor(indigoBottom.withAlphaComponent(0.28).cgColor)
        context.addPath(CGPath(
            roundedRect: rule,
            cornerWidth: ruleHeight / 2,
            cornerHeight: ruleHeight / 2,
            transform: nil
        ))
        context.fillPath()
        ruleY -= ruleHeight + gap
    }
}

// MARK: - Rendering

func renderPNG(size: Int) -> Data {
    let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setAllowsAntialiasing(true)
    context.interpolationQuality = .high

    drawIcon(size: CGFloat(size), in: context)

    let image = context.makeImage()!
    let rep = NSBitmapImageRep(cgImage: image)
    return rep.representation(using: .png, properties: [:])!
}

// MARK: - Iconset assembly

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appending(path: "Resources/Stash.iconset")
let icns = root.appending(path: "Resources/Stash.icns")

try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

/// `iconutil` requires exactly these names.
let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

for variant in variants {
    let data = renderPNG(size: variant.pixels)
    try data.write(to: iconset.appending(path: "\(variant.name).png"))
}

// A standalone 1024 PNG for the README and anywhere a .icns is not usable.
try renderPNG(size: 1024).write(to: root.appending(path: "docs/icon.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    FileHandle.standardError.write(Data("iconutil failed\n".utf8))
    exit(1)
}

try? FileManager.default.removeItem(at: iconset)
print("Wrote \(icns.path)")
