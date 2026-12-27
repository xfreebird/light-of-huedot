// Makes the macOS icon from the iOS one: the same picture in the rounded square a Mac icon has,
// with the margin and the soft shadow of Apple's template. Usage: make_mac_icon <icon-1024.png> <output folder>
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 3,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, nil),
      let art = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write("usage: make_mac_icon <icon-1024.png> <output folder>\n".data(using: .utf8)!)
    exit(2)
}
let folder = URL(fileURLWithPath: arguments[2])

func render(_ pixels: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.interpolationQuality = .high
    let unit = CGFloat(pixels) / 1024
    // Apple's template: an 824 point square on a 1024 point canvas, corners of about 185 points.
    let body = CGRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    let outline = CGPath(roundedRect: body, cornerWidth: 185.4 * unit, cornerHeight: 185.4 * unit, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 20 * unit, color: CGColor(gray: 0, alpha: 0.3))
    context.addPath(outline)
    context.setFillColor(CGColor(srgbRed: 0x0B / 255, green: 0x0D / 255, blue: 0x17 / 255, alpha: 1))
    context.fillPath()
    context.restoreGState()
    context.addPath(outline)
    context.clip()
    context.draw(art, in: body)
    return context.makeImage()!
}

for pixels in [16, 32, 64, 128, 256, 512, 1024] {
    let url = folder.appendingPathComponent("icon-mac-\(pixels).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, render(pixels), nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(url.path)") }
}
print("wrote 7 sizes to \(folder.path)")
