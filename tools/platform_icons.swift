// Draws the app icon for every app, from one scene: a glowing sphere, a ring around it and four small
// coloured spheres on the ring (see "The scene" below, and spec/intro.md for the same scene in motion).
//
//   xcrun swift tools/platform_icons.swift ios
//
// writes, under the folder given:
//   LightOfDot/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png          (iPhone, iPad; the source of
//                                          tools/mac_icon.swift, tools/feature_graphic.swift and windows/scripts/make-icons.py)
//   LightOfDotTV/Resources/Assets.xcassets/App Icon & Top Shelf Image.brandassets   (Apple TV: layers, Top Shelf)
//   LightOfDotVision/Resources/Assets.xcassets/AppIcon.solidimagestack              (Vision Pro: layers)
//   LightOfDotWatch/Resources/Assets.xcassets/AppIcon.appiconset                    (Apple Watch: one picture)
// and beside that folder:
//   android/app/src/main/res/mipmap-*/ic_launcher_foreground.png, ic_launcher_background.png   (adaptive icon)
//   android/app/src/main/res/drawable/ic_launcher_monochrome.xml                    (the one-colour icon)
//   fastlane/metadata/android/en-US/images/icon.png                                 (Google Play listing)
//   docs/icon.png                                                                   (the website)
// Each Apple catalogue also gets the accent colour of the app.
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

func glow(_ context: CGContext, at centre: CGPoint, radius: CGFloat, stops: [(CGFloat, CGColor)], adds: Bool = false) {
    let gradient = CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    context.saveGState()
    // Light that adds to what is under it, instead of laying a film over it.
    if adds { context.setBlendMode(.plusLighter) }
    context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: radius, options: [])
    context.restoreGState()
}

// MARK: - The scene
//
// The icon is a small scene with depth: a glowing sphere, a ring around it that is seen from a little above
// (so its far half passes behind the sphere and its near half in front), and four small spheres that ride
// the ring. Light comes from the upper left. `spec/intro.md` describes the same scene in motion; the numbers
// here are the ones the intro comes to rest on.

/// Everything is in units of the picture's height times `scale`, from the middle, with y growing upwards.
enum Scene {
    static let sphereRadius: CGFloat = 0.212
    /// The ring: half its width, half its height as seen, and how far it is rolled (negative is clockwise).
    static let ringAcross: CGFloat = 0.405
    static let ringAlong: CGFloat = 0.128
    static let ringRoll: CGFloat = -16 * .pi / 180
    /// How much nearer things grow and farther things shrink.
    static let depth: CGFloat = 0.30

    /// The small spheres: where on the ring (degrees, 0 on the right, counter-clockwise, the lower half
    /// being the near one), their size at the ring's own distance, and their colour.
    static let orbs: [(angle: CGFloat, radius: CGFloat, r: Int, g: Int, b: Int)] = [
        (300, 0.040, 41, 121, 255),    // blue, nearest, in front of the sphere's edge
        (212, 0.035, 255, 45, 85),     // red, near, on the left
        (38, 0.036, 140, 92, 255),     // violet, far, on the right
        (148, 0.034, 0, 230, 150),     // green, far, on the left
    ]

    /// A point of the ring and how near it is: 1 nearest, -1 farthest.
    static func onRing(_ degrees: CGFloat, spread: CGFloat) -> (x: CGFloat, y: CGFloat, near: CGFloat) {
        let angle = degrees * .pi / 180
        let x = ringAcross * spread * cos(angle), y = ringAlong * sin(angle)
        return (x * cos(ringRoll) - y * sin(ringRoll), x * sin(ringRoll) + y * cos(ringRoll), -sin(angle))
    }
}

/// A lit ball: bright where the light falls, darker towards the far edge, with a soft shine and a thin cool
/// edge on the side away from the light.
func ball(_ context: CGContext, at centre: CGPoint, radius: CGFloat, stops: [(CGFloat, CGColor)], shine: CGFloat, edge: CGColor) {
    context.saveGState()
    context.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    context.clip()
    let lit = CGPoint(x: centre.x - radius * 0.34, y: centre.y + radius * 0.38)
    let body = CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    context.drawRadialGradient(body, startCenter: lit, startRadius: 0, endCenter: centre, endRadius: radius,
                               options: [.drawsAfterEndLocation])
    // The cool edge: a ring of light whose circle is pushed towards the light, so that it only shows on
    // the other side.
    let pushed = CGPoint(x: centre.x - radius * 0.20, y: centre.y + radius * 0.22)
    let clear = edge.copy(alpha: 0)!
    let rim = CGGradient(colorsSpace: space, colors: [clear, clear, edge] as CFArray, locations: [0, 0.86, 1])!
    context.drawRadialGradient(rim, startCenter: pushed, startRadius: 0, endCenter: pushed, endRadius: radius * 1.26, options: [])
    // The shine: a soft white oval, turned to lie along the edge it is near.
    context.translateBy(x: centre.x - radius * 0.36, y: centre.y + radius * 0.44)
    context.rotate(by: 40 * .pi / 180)
    context.scaleBy(x: 1, y: 0.62)
    let white = CGGradient(colorsSpace: space, colors: [colour(255, 255, 255, shine), colour(255, 255, 255, shine * 0.35), colour(255, 255, 255, 0)] as CFArray,
                           locations: [0, 0.45, 1])!
    context.drawRadialGradient(white, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius * 0.42, options: [])
    context.restoreGState()
}

/// One half of the ring. The line grows thicker and brighter as it comes nearer, without a step where
/// the two halves meet: its outline is one shape, filled once, with a fade from the far side to the near.
func ring(_ context: CGContext, centre: CGPoint, unit: CGFloat, spread: CGFloat, near: Bool) {
    context.saveGState()
    context.translateBy(x: centre.x, y: centre.y)
    context.rotate(by: Scene.ringRoll)
    let across = Scene.ringAcross * spread * unit, along = Scene.ringAlong * unit
    let steps = 160
    var outer: [CGPoint] = [], inner: [CGPoint] = []
    for step in 0...steps {
        // The near half is the lower one.
        let angle = (near ? CGFloat.pi : 0) + CGFloat.pi * CGFloat(step) / CGFloat(steps)
        let point = CGPoint(x: across * cos(angle), y: along * sin(angle))
        // Across the line: the direction that is square to the ellipse here.
        var normal = CGPoint(x: along * cos(angle), y: across * sin(angle))
        let length = max(hypot(normal.x, normal.y), 0.0001)
        normal = CGPoint(x: normal.x / length, y: normal.y / length)
        let amount = (1 - sin(angle)) / 2          // 0 farthest, 1 nearest
        let half = unit * (0.0040 + 0.0062 * amount) / 2
        outer.append(CGPoint(x: point.x + normal.x * half, y: point.y + normal.y * half))
        inner.append(CGPoint(x: point.x - normal.x * half, y: point.y - normal.y * half))
    }
    let outline = CGMutablePath()
    outline.addLines(between: outer + inner.reversed())
    outline.closeSubpath()
    context.addPath(outline)
    context.clip()
    // Nearness goes with height here: the top of the ellipse is the far side.
    let fade = CGGradient(colorsSpace: space, colors: [colour(200, 206, 255, 0.16), colour(206, 212, 255, 0.74)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(fade, start: CGPoint(x: 0, y: along), end: CGPoint(x: 0, y: -along),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

func orb(_ context: CGContext, _ item: (angle: CGFloat, radius: CGFloat, r: Int, g: Int, b: Int), centre: CGPoint, unit: CGFloat, spread: CGFloat) {
    let place = Scene.onRing(item.angle, spread: spread)
    let at = CGPoint(x: centre.x + place.x * unit, y: centre.y + place.y * unit)
    let radius = item.radius * unit * (1 + Scene.depth * place.near)
    let far = place.near < 0
    glow(context, at: at, radius: radius * 3.6, stops: [
        (0, colour(item.r, item.g, item.b, far ? 0.34 : 0.50)), (0.4, colour(item.r, item.g, item.b, far ? 0.12 : 0.18)),
        (1, colour(item.r, item.g, item.b, 0)),
    ], adds: true)
    func mix(_ value: Int, _ towards: Int, _ amount: CGFloat) -> Int { Int((CGFloat(value) + (CGFloat(towards) - CGFloat(value)) * amount).rounded()) }
    let light = colour(mix(item.r, 255, 0.72), mix(item.g, 255, 0.72), mix(item.b, 255, 0.72))
    let dark = colour(mix(item.r, 0, 0.58), mix(item.g, 0, 0.58), mix(item.b, 0, 0.58))
    ball(context, at: at, radius: radius,
         stops: [(0, light), (0.34, colour(item.r, item.g, item.b)), (1, dark)],
         shine: 0.85, edge: colour(210, 214, 255, 0.35))
}

/// The dark field alone, for the back of the Android icon.
func field(width: Int, height: Int) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    paintField(context, width: CGFloat(width), height: CGFloat(height))
    return context.makeImage()!
}

func paintField(_ context: CGContext, width w: CGFloat, height h: CGFloat) {
    context.setFillColor(colour(8, 9, 18))
    context.fill(CGRect(x: 0, y: 0, width: w, height: h))
    // A little indigo in the middle of the dark, so that the field has depth too.
    glow(context, at: CGPoint(x: w / 2, y: h / 2), radius: max(w, h) * 0.78, stops: [
        (0, colour(34, 36, 84)), (0.5, colour(17, 19, 42)), (1, colour(8, 9, 18)),
    ])
}

/// One layer, or all of them when `layers` holds all three. `spread` widens the ring on wide pictures.
/// Back: the field, the sphere's light and what is behind the sphere. Middle: the sphere. Front: what
/// passes in front of it.
func draw(width: Int, height: Int, layers: Set<Layer>, spread: CGFloat = 1, scale: CGFloat = 1, field: Bool = true) -> CGImage {
    let opaque = layers.contains(.back) && field
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast).rawValue
    )!
    let w = CGFloat(width), h = CGFloat(height)
    let unit = h * scale
    let centre = CGPoint(x: w / 2, y: h / 2)
    if layers.contains(.back) {
        if field { paintField(context, width: w, height: h) }
        // The sphere is the light of the scene: its glow reaches a little past the ring.
        glow(context, at: centre, radius: unit * 0.47, stops: [
            (0, colour(255, 168, 60, 0.66)), (0.46, colour(255, 150, 48, 0.42)), (0.72, colour(255, 128, 40, 0.10)),
            (1, colour(255, 120, 30, 0)),
        ], adds: true)
        ring(context, centre: centre, unit: unit, spread: spread, near: false)
        for item in Scene.orbs where Scene.onRing(item.angle, spread: spread).near < 0 {
            orb(context, item, centre: centre, unit: unit, spread: spread)
        }
    }
    if layers.contains(.middle) {
        ball(context, at: centre, radius: Scene.sphereRadius * unit,
             stops: [(0, colour(255, 253, 240)), (0.16, colour(255, 240, 178)), (0.46, colour(255, 200, 84)),
                     (0.76, colour(250, 148, 40)), (0.93, colour(214, 100, 24)), (1, colour(160, 66, 18))],
             shine: 1.0, edge: colour(255, 214, 170, 0.34))
    }
    if layers.contains(.front) {
        ring(context, centre: centre, unit: unit, spread: spread, near: true)
        // The nearest last, so that it lies on top.
        let near = Scene.orbs.filter { Scene.onRing($0.angle, spread: spread).near >= 0 }
        for item in near.sorted(by: { Scene.onRing($0.angle, spread: spread).near < Scene.onRing($1.angle, spread: spread).near }) {
            orb(context, item, centre: centre, unit: unit, spread: spread)
        }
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

let whole: Set<Layer> = [.back, .middle, .front]

// iPhone and iPad: one square picture; the system rounds its corners.
write(draw(width: 1024, height: 1024, layers: whole),
      root.appendingPathComponent("LightOfDot/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png"))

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
                // The ring is a little wider on the 5:3 icon than on the square one.
                write(draw(width: width * scale, height: height * scale, layers: [layer], spread: 1.35),
                      layerFolder.appendingPathComponent("Content.imageset/\(file)"))
                images.append(["filename": file, "idiom": "tv", "scale": "\(scale)x"])
            }
            json(["images": images, "info": info], layerFolder.appendingPathComponent("Content.imageset/Contents.json"))
        }
    }
    for (set, width, spread) in [("Top Shelf Image.imageset", 1920, CGFloat(1.9)), ("Top Shelf Image Wide.imageset", 2320, CGFloat(2.2))] {
        var images: [[String: String]] = []
        for scale in [1, 2] {
            let file = scale == 1 ? "shelf.png" : "shelf@2x.png"
            write(draw(width: width * scale, height: 720 * scale, layers: whole, spread: spread, scale: 0.9),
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
    write(draw(width: 1024, height: 1024, layers: whole, scale: 0.84), set.appendingPathComponent("icon-1024.png"))
    json(["images": [["filename": "icon-1024.png", "idiom": "universal", "platform": "watchos", "size": "1024x1024"]], "info": info],
         set.appendingPathComponent("Contents.json"))
}
// Android: the adaptive icon's two layers at every density. The launcher shows the middle two thirds of
// the 108 dp square, so the scene is drawn smaller than on the other icons.
let repo = root.standardizedFileURL.deletingLastPathComponent()
let androidScale: CGFloat = 0.66
do {
    let res = repo.appendingPathComponent("android/app/src/main/res")
    for (density, side) in [("mdpi", 108), ("hdpi", 162), ("xhdpi", 216), ("xxhdpi", 324), ("xxxhdpi", 432)] {
        let folder = res.appendingPathComponent("mipmap-\(density)")
        write(draw(width: side, height: side, layers: whole, scale: androidScale, field: false), folder.appendingPathComponent("ic_launcher_foreground.png"))
        write(field(width: side, height: side), folder.appendingPathComponent("ic_launcher_background.png"))
    }
    // One colour, for themed icons: the sphere, the ring where it shows beside the sphere, and the four
    // small spheres. A picture in one colour cannot show the ring crossing in front.
    let side: CGFloat = 108, unit = side * androidScale
    func place(_ x: CGFloat, _ y: CGFloat) -> String { String(format: "%.2f,%.2f", side / 2 + x * unit, side / 2 - y * unit) }
    func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> String {
        let r = radius * unit, cx = side / 2 + x * unit, cy = side / 2 - y * unit
        return String(format: "M%.2f,%.2fm-%.2f,0a%.2f,%.2f 0,1 1,%.2f 0a%.2f,%.2f 0,1 1,-%.2f 0", cx, cy, r, r, r, r * 2, r, r, r * 2)
    }
    var paths = ["    <path\n        android:fillColor=\"#FFFFFF\"\n        android:pathData=\"\(circle(0, 0, Scene.sphereRadius))\" />"]
    var run: [String] = []
    var runs: [[String]] = []
    for step in 0...240 {
        let point = Scene.onRing(CGFloat(step) * 1.5, spread: 1)
        if hypot(point.x, point.y) > Scene.sphereRadius + 0.03 { run.append(place(point.x, point.y)) } else if !run.isEmpty { runs.append(run); run = [] }
    }
    if !run.isEmpty { runs.append(run) }
    for piece in runs where piece.count > 1 {
        let line = "M" + piece.joined(separator: "L")
        paths.append("    <path\n        android:strokeColor=\"#FFFFFF\"\n        android:strokeWidth=\"1.4\"\n        android:strokeLineCap=\"round\"\n        android:pathData=\"\(line)\" />")
    }
    for item in Scene.orbs {
        let point = Scene.onRing(item.angle, spread: 1)
        paths.append("    <path\n        android:fillColor=\"#FFFFFF\"\n        android:pathData=\"\(circle(point.x, point.y, item.radius * (1 + Scene.depth * point.near)))\" />")
    }
    let xml = """
    <?xml version="1.0" encoding="utf-8"?>
    <!-- Made by tools/platform_icons.swift; do not edit by hand. -->
    <vector xmlns:android="http://schemas.android.com/apk/res/android"
        android:width="108dp"
        android:height="108dp"
        android:viewportWidth="108"
        android:viewportHeight="108">
    \(paths.joined(separator: "\n"))
    </vector>

    """
    try! xml.write(to: res.appendingPathComponent("drawable/ic_launcher_monochrome.xml"), atomically: true, encoding: .utf8)
}

// The Google Play listing and the website.
write(draw(width: 512, height: 512, layers: whole), repo.appendingPathComponent("fastlane/metadata/android/en-US/images/icon.png"))
write(draw(width: 256, height: 256, layers: whole), repo.appendingPathComponent("docs/icon.png"))
print("icons written under \(root.path) and beside it")
