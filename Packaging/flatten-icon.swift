// Renders Packaging/AppIcon.icon flat into an .iconset, for machines without Xcode.
//
//   swift Packaging/flatten-icon.swift Packaging/AppIcon.icon <out>.iconset
//
// With Xcode installed, scripts/make-app.sh compiles the .icon with actool instead, which
// keeps the layered glass, the dark and tinted appearances, and the system's own shape.
// This fallback draws the default (light) appearance only: the background fill, then each
// layer's SVG at its opacity, inside the classic macOS icon shape (an 824-point rounded
// square centred on a 1024-point canvas, with a soft shadow). It reads only the keys
// AppIcon.icon uses.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: flatten-icon.swift <icon document> <output.iconset>\n".utf8))
    exit(64)
}
let document = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2])

struct Layer: Decodable {
    var imageName: String
    var opacity: Double?
    enum CodingKeys: String, CodingKey { case imageName = "image-name", opacity }
}
struct Group: Decodable { var layers: [Layer] }
struct Fill: Decodable {
    var linearGradient: [String]?
    var solid: String?
    enum CodingKeys: String, CodingKey { case linearGradient = "linear-gradient", solid }
}
struct Specialization: Decodable { var appearance: String?; var value: Fill }
struct Icon: Decodable {
    var fill: Fill?
    var fillSpecializations: [Specialization]?
    var groups: [Group]
    enum CodingKeys: String, CodingKey { case fill, fillSpecializations = "fill-specializations", groups }
}

func color(_ text: String) -> NSColor {
    // "srgb:0.20000,0.24500,0.32000,1.00000" or "extended-srgb:…"
    let parts = text.split(separator: ":").last.map { $0.split(separator: ",").compactMap { Double($0) } } ?? []
    guard parts.count == 4 else { return .black }
    return NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: parts[3])
}

let decoder = JSONDecoder()
let icon: Icon
do {
    icon = try decoder.decode(Icon.self, from: Data(contentsOf: document.appendingPathComponent("icon.json")))
} catch {
    FileHandle.standardError.write(Data("flatten-icon: cannot read \(document.path)/icon.json: \(error)\n".utf8))
    exit(1)
}
let fill = icon.fillSpecializations?.first { $0.appearance == nil }?.value ?? icon.fill

func render(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 20
    shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    if let stops = fill?.linearGradient, stops.count >= 2 {
        NSGradient(colors: stops.map(color))?.draw(in: body, angle: -90)   // first colour at the top
    } else {
        (fill?.solid.map(color) ?? .darkGray).setFill()
        body.fill()
    }
    // icon.json lists the frontmost group and layer first.
    for group in icon.groups.reversed() {
        for layer in group.layers.reversed() {
            let url = document.appendingPathComponent("Assets").appendingPathComponent(layer.imageName)
            guard let image = NSImage(contentsOf: url) else {
                FileHandle.standardError.write(Data("flatten-icon: cannot load \(url.path)\n".utf8))
                exit(1)
            }
            image.draw(in: body, from: .zero, operation: .sourceOver, fraction: layer.opacity ?? 1)
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

try? FileManager.default.removeItem(at: output)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let png = render(pixels: points * scale).representation(using: .png, properties: [:])!
        try png.write(to: output.appendingPathComponent(name))
    }
}
