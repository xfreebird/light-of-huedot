// Draws the Google Play feature graphic (1024 x 500, no transparency): the app's dark page, glowing light
// dots, the app icon, the name and one line under it.
// Usage: xcrun swift tools/feature_graphic.swift <icon-1024.png> <output.png>
import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 3,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, nil),
      let icon = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write("usage: feature_graphic <icon-1024.png> <output.png>\n".data(using: .utf8)!)
    exit(2)
}

let width = 1024, height = 500
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// No alpha channel: Google Play refuses a feature graphic that has one.
let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
)!
context.interpolationQuality = .high

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// Positions below are measured from the top left, as in a drawing program; CoreGraphics counts from the bottom.
func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: CGFloat(height) - y) }

/// A light: a soft halo that fades out, and the dot itself, a little brighter in the middle.
func light(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, colour: UInt32, halo: CGFloat = 2.6) {
    let centre = point(x, y)
    let glow = CGGradient(colorsSpace: space, colors: [rgb(colour, 0.55), rgb(colour, 0.16), rgb(colour, 0)] as CFArray,
                          locations: [0, 0.5, 1])!
    context.drawRadialGradient(glow, startCenter: centre, startRadius: radius * 0.6, endCenter: centre,
                               endRadius: radius * halo, options: [])
    context.saveGState()
    context.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    context.clip()
    let body = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.38), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    context.setFillColor(rgb(colour))
    context.fill(CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    let shine = CGPoint(x: centre.x - radius * 0.25, y: centre.y + radius * 0.3)
    context.drawRadialGradient(body, startCenter: shine, startRadius: 0, endCenter: shine, endRadius: radius * 1.1, options: [])
    context.restoreGState()
}

func text(_ string: String, x: CGFloat, baseline: CGFloat, size: CGFloat, weight: NSFont.Weight, colour: CGColor) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour,
        .kern: size * -0.01,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    context.textPosition = point(x, baseline)
    CTLineDraw(line, context)
}

// The page: the app's dark background with a faint indigo dawn behind the lights.
context.setFillColor(rgb(0x0B0D17))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
let dawn = CGGradient(colorsSpace: space, colors: [rgb(0x3D4ED8, 0.30), rgb(0x3D4ED8, 0)] as CFArray, locations: [0, 1])!
context.drawRadialGradient(dawn, startCenter: point(800, 250), startRadius: 0, endCenter: point(800, 250),
                           endRadius: 460, options: [])

// Small far lights, like the ones around the dot of the icon.
for (x, y, radius, colour) in [
    (566, 74, 5, 0x8C9EFF), (634, 438, 6, 0xFF3B5C), (960, 52, 5, 0x22D3A6), (992, 452, 6, 0x3B82F6),
    (470, 446, 4, 0xFFC857), (548, 250, 4, 0x9B5CFF),
] as [(CGFloat, CGFloat, CGFloat, UInt32)] {
    light(x, y, radius: radius, colour: colour, halo: 3.4)
}

// Six lights in two rows, as the app's stage shows a room.
let colours: [UInt32] = [0xFFB03B, 0xFF5E8A, 0x9B5CFF, 0x22D3A6, 0x3B9DFF, 0x7C8CFF]
for (index, colour) in colours.enumerated() {
    let column = CGFloat(index % 3), row = CGFloat(index / 3)
    light(690 + column * 112, 190 + row * 120, radius: 40, colour: colour)
}

// The app icon in a rounded square, with a hairline so its dark edge does not melt into the page.
let frame = CGRect(x: 72, y: CGFloat(height) - 92 - 112, width: 112, height: 112)
let outline = CGPath(roundedRect: frame, cornerWidth: 26, cornerHeight: 26, transform: nil)
context.saveGState()
context.addPath(outline)
context.clip()
context.draw(icon, in: frame)
context.restoreGState()
context.addPath(outline)
context.setStrokeColor(rgb(0xFFFFFF, 0.14))
context.setLineWidth(1.5)
context.strokePath()

text("Light of Huedot", x: 70, baseline: 300, size: 62, weight: .bold, colour: rgb(0xFFFFFF))
text("Light shows for Hue lights", x: 72, baseline: 350, size: 29, weight: .regular, colour: rgb(0xFFFFFF, 0.72))

let output = URL(fileURLWithPath: arguments[2])
let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(output.path)") }
print("wrote \(width) x \(height) to \(output.path)")
