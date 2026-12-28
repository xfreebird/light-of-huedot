// Removes the alpha channel from PNG pictures, in place.
//
// A picture taken from the Apple Vision Pro simulator ("xcrun simctl io <device> screenshot") has an alpha
// channel, and App Store Connect refuses screenshots that have one. Nothing in such a picture is
// transparent, so nothing is lost. Pictures without an alpha channel are left alone.
//
//     xcrun swift tools/opaque_png.swift fastlane/screenshots/vision/en-US/*.png

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let paths = CommandLine.arguments.dropFirst()
if paths.isEmpty {
    fail("usage: xcrun swift tools/opaque_png.swift <picture.png> ...")
}

for path in paths {
    let url = URL(fileURLWithPath: path)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fail("\(path): not a picture")
    }
    let opaque: Set<CGImageAlphaInfo> = [.none, .noneSkipFirst, .noneSkipLast]
    if opaque.contains(image.alphaInfo) {
        print("\(path): has no alpha channel")
        continue
    }
    guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
          ) else {
        fail("\(path): cannot be redrawn")
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let result = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fail("\(path): cannot be written")
    }
    CGImageDestinationAddImage(destination, result, nil)
    guard CGImageDestinationFinalize(destination) else {
        fail("\(path): cannot be written")
    }
    print("\(path): alpha channel removed")
}
