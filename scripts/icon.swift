// SPDX-License-Identifier: GPL-2.0-only
// Run swift scripts/icon.swift > AppIcon.png to render the original artwork.
import AppKit

let bitmap = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
  bytesPerRow: 0, bitsPerPixel: 0)
guard let bitmap, let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
  fatalError("Cannot create icon canvas")
}
NSGraphicsContext.current = context

func color(_ rgb: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
    blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

func shape(
  _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
  _ radius: CGFloat, _ top: Int, _ bottom: Int
) {
  let path = NSBezierPath(
    roundedRect: NSRect(x: x, y: y, width: width, height: height),
    xRadius: radius, yRadius: radius)
  NSGradient(starting: color(top), ending: color(bottom))?.draw(in: path, angle: -90)
}

// Molded graphite shell and inset face.
shape(52, 44, 920, 926, 205, 0x626571, 0x0C0B14)
shape(63, 72, 898, 889, 197, 0x383844, 0x171620)
shape(95, 113, 834, 817, 170, 0x100F18, 0x52525A)
shape(101, 120, 822, 803, 164, 0x211F2A, 0x34313C)
for y in stride(from: 338, to: 810, by: 26) {
  shape(148, CGFloat(y), 728, 10, 5, 0x12111B, 0x262531)
}
// A sunset stripe and two arcade buttons.
for (index, tint) in [0xF85838, 0xFF9639, 0xFFDC84].enumerated() {
  shape(187, 214 + CGFloat(index * 31), 650, 24, 12, tint, tint)
}
for x: CGFloat in [635, 780] {
  let y: CGFloat = x == 635 ? 405 : 480
  shape(x - 83, y - 85, 166, 166, 83, 0x080811, 0x64606A)
  shape(x - 68, y - 68, 136, 136, 68, 0xB3431C, 0x751821)
  shape(x - 66, y - 49, 132, 132, 66, 0xFFE38D, 0xF96B26)
}
// Boot, chrome shaft and lacquered ball.
for level in 0..<3 {
  let inset = CGFloat(level * 38)
  let halfWidth = 200 - inset
  shape(365 - halfWidth, 340 + inset, halfWidth * 2, 99, 49, 0x777784, 0x090914)
}
shape(314, 464, 102, 194, 34, 0xBDBDCC, 0x555361)
shape(333, 476, 23, 170, 10, 0xFFFBED, 0xDDDFEB)
shape(184, 522, 362, 362, 181, 0xFFB669, 0x8C1025)
shape(190, 554, 350, 325, 162, 0xFF7936, 0xDF1727)
shape(247, 746, 95, 72, 36, 0xFFF4C7, 0xFFAE64)
guard let png = bitmap.representation(using: .png, properties: [:]) else {
  fatalError("PNG encoding failed")
}
FileHandle.standardOutput.write(png)
