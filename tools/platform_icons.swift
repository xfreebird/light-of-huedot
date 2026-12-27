// Draws the app icon for the platforms that want it in layers or in other shapes, in the picture of the
// iOS icon: a warm dot in the middle of a dark field, with four small coloured dots around it.
//
//   xcrun swift tools/platform_icons.swift ios
//
// writes, under the folder given:
//   LightOfDotTV/Resources/Assets.xcassets/App Icon & Top Shelf Image.brandassets   (Apple TV: layers, Top Shelf)
//   LightOfDotVision/Resources/Assets.xcassets/AppIcon.solidimagestack              (Vision Pro: layers)
//   LightOfDotWatch/Resources/Assets.xcassets/AppIcon.appiconset                    (Apple Watch: one picture)
// Each catalogue also gets the accent colour of the app.
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: platform_icons <ios folder>\n".data(using: .utf8)!)
    exit(2)
}
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

enum Layer { case back, middle, front }

func colour(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
}

func glow(_ context: CGContext, at centre: CGPoint, radius: CGFloat, stops: [(CGFloat, CGColor)]) {
    let gradient = CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: radius, options: [])
}

/// The small dots, as offsets from the middle in units of the picture's height (y grows upwards).
let smallDots: [(x: CGFloat, y: CGFloat, radius: CGFloat, r: Int, g: Int, b: Int)] = [
    (-0.311, 0.146, 0.018, 255, 30, 70),     // red
    (0.198, 0.254, 0.026, 124, 77, 255),     // violet
    (0.330, -0.107, 0.020, 0, 230, 150),     // green
    (-0.205, -0.262, 0.024, 41, 121, 255),   // blue
]

/// One layer, or all of them when `layers` holds all three. `spread` widens the small dots on wide pictures.
func draw(width: Int, height: Int, layers: Set<Layer>, spread: CGFloat = 1, scale: CGFloat = 1) -> CGImage {
    let opaque = layers.contains(.back)
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast).rawValue
    )!
    let w = CGFloat(width), h = CGFloat(height)
    let unit = h * scale
    let centre = CGPoint(x: w / 2, y: h / 2)
    if layers.contains(.back) {
        context.setFillColor(colour(11, 13, 23))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        glow(context, at: centre, radius: unit * 0.56, stops: [
            (0, colour(255, 170, 70, 0.52)), (0.45, colour(255, 160, 60, 0.30)), (1, colour(255, 150, 50, 0)),
        ])
    }
    if layers.contains(.middle) {
        for dot in smallDots {
            let at = CGPoint(x: centre.x + dot.x * unit * spread, y: centre.y + dot.y * unit)
            glow(context, at: at, radius: dot.radius * unit * 3.2, stops: [
                (0, colour(dot.r, dot.g, dot.b, 0.55)), (1, colour(dot.r, dot.g, dot.b, 0)),
            ])
            context.setFillColor(colour(dot.r, dot.g, dot.b))
            let radius = dot.radius * unit
            context.fillEllipse(in: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2))
        }
    }
    if layers.contains(.front) {
        let radius = unit * 0.147
        context.saveGState()
        context.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        context.clip()
        glow(context, at: centre, radius: radius, stops: [
            (0, colour(255, 244, 218)), (0.28, colour(255, 236, 190)), (1, colour(255, 200, 92)),
        ])
        context.restoreGState()
    }
    return context.makeImage()!
}

func write(_ image: CGImage, _ url: URL) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(url.path)") }
}

func json(_ value: Any, _ url: URL) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try! JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
    try! (data + Data("\n".utf8)).write(to: url)
}

let info: [String: Any] = ["author": "xcode", "version": 1]
let layerNames: [(String, Layer)] = [("Front", .front), ("Middle", .middle), ("Back", .back)]

func catalogue(_ target: String) -> URL {
    let url = root.appendingPathComponent("\(target)/Resources/Assets.xcassets")
    json(["info": info], url.appendingPathComponent("Contents.json"))
    // The app's tint: indigo on a light page, a paler indigo on a dark one.
    json([
        "colors": [
            ["idiom": "universal", "color": ["color-space": "srgb", "components": ["red": "0x3D", "green": "0x4E", "blue": "0xD8", "alpha": "1.000"]]],
            ["idiom": "universal", "appearances": [["appearance": "luminosity", "value": "dark"]],
             "color": ["color-space": "srgb", "components": ["red": "0x8C", "green": "0x9E", "blue": "0xFF", "alpha": "1.000"]]],
        ],
        "info": info,
    ], url.appendingPathComponent("AccentColor.colorset/Contents.json"))
    return url
}

// Apple TV: two layered icons and the two Top Shelf pictures.
do {
    let brand = catalogue("LightOfDotTV").appendingPathComponent("App Icon & Top Shelf Image.brandassets")
    json([
        "assets": [
            ["filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"],
            ["filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"],
            ["filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"],
            ["filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"],
        ],
        "info": info,
    ], brand.appendingPathComponent("Contents.json"))
    for (stack, width, height, scales) in [("App Icon.imagestack", 400, 240, [1, 2]), ("App Icon - App Store.imagestack", 1280, 768, [1])] {
        let folder = brand.appendingPathComponent(stack)
        json(["info": info, "layers": layerNames.map { ["filename": "\($0.0).imagestacklayer"] }], folder.appendingPathComponent("Contents.json"))
        for (name, layer) in layerNames {
            let layerFolder = folder.appendingPathComponent("\(name).imagestacklayer")
            json(["info": info], layerFolder.appendingPathComponent("Contents.json"))
            var images: [[String: String]] = []
            for scale in scales {
                let file = scale == 1 ? "\(name.lowercased()).png" : "\(name.lowercased())@\(scale)x.png"
                // The dots sit a little wider on the 5:3 icon than on the square one.
                write(draw(width: width * scale, height: height * scale, layers: [layer], spread: 1.35),
                      layerFolder.appendingPathComponent("Content.imageset/\(file)"))
                images.append(["filename": file, "idiom": "tv", "scale": "\(scale)x"])
            }
            json(["images": images, "info": info], layerFolder.appendingPathComponent("Content.imageset/Contents.json"))
        }
    }
    for (set, width, spread) in [("Top Shelf Image.imageset", 1920, CGFloat(2.6)), ("Top Shelf Image Wide.imageset", 2320, CGFloat(3.1))] {
        var images: [[String: String]] = []
        for scale in [1, 2] {
            let file = scale == 1 ? "shelf.png" : "shelf@2x.png"
            write(draw(width: width * scale, height: 720 * scale, layers: [.back, .middle, .front], spread: spread, scale: 0.9),
                  brand.appendingPathComponent("\(set)/\(file)"))
            images.append(["filename": file, "idiom": "tv", "scale": "\(scale)x"])
        }
        json(["images": images, "info": info], brand.appendingPathComponent("\(set)/Contents.json"))
    }
}

// Vision Pro: three square layers; the system cuts the circle and adds the depth.
do {
    let stack = catalogue("LightOfDotVision").appendingPathComponent("AppIcon.solidimagestack")
    json(["info": info, "layers": layerNames.map { ["filename": "\($0.0).solidimagestacklayer"] }], stack.appendingPathComponent("Contents.json"))
    for (name, layer) in layerNames {
        let layerFolder = stack.appendingPathComponent("\(name).solidimagestacklayer")
        json(["info": info], layerFolder.appendingPathComponent("Contents.json"))
        let file = "\(name.lowercased()).png"
        // Kept inside the circle the system cuts out of the square.
        write(draw(width: 1024, height: 1024, layers: [layer], scale: 0.86), layerFolder.appendingPathComponent("Content.imageset/\(file)"))
        json(["images": [["filename": file, "idiom": "vision", "scale": "2x"]], "info": info],
             layerFolder.appendingPathComponent("Content.imageset/Contents.json"))
    }
}

// Apple Watch: one picture, which the system cuts into a circle.
do {
    let set = catalogue("LightOfDotWatch").appendingPathComponent("AppIcon.appiconset")
    write(draw(width: 1024, height: 1024, layers: [.back, .middle, .front], scale: 0.84), set.appendingPathComponent("icon-1024.png"))
    json(["images": [["filename": "icon-1024.png", "idiom": "universal", "platform": "watchos", "size": "1024x1024"]], "info": info],
         set.appendingPathComponent("Contents.json"))
}
print("icons written under \(root.path)")
