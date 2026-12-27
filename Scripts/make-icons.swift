import AppKit

// Draws both app icons. Usage: swift Scripts/make-icons.swift <project root>
let root = URL(filePath: CommandLine.arguments[1])

func draw(size: Int, inset: CGFloat, rounded: Bool, colors: [NSColor]) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let full = CGFloat(size)
    let unit = full * (1 - inset * 2) / 1024
    let transform = NSAffineTransform()
    transform.translateX(by: full * inset, yBy: full * inset)
    transform.scale(by: unit)
    transform.concat()

    let canvas = NSRect(x: 0, y: 0, width: 1024, height: 1024)
    let shape = NSBezierPath(roundedRect: canvas, xRadius: rounded ? 228 : 0, yRadius: rounded ? 228 : 0)
    NSGradient(colors: colors)!.draw(in: shape, angle: -60)

    // Screen
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 172, y: 340, width: 680, height: 460), xRadius: 56, yRadius: 56).fill()
    NSBezierPath(roundedRect: NSRect(x: 452, y: 240, width: 120, height: 110), xRadius: 8, yRadius: 8).fill()
    NSBezierPath(roundedRect: NSRect(x: 352, y: 208, width: 320, height: 48), xRadius: 24, yRadius: 24).fill()
    NSGradient(colors: colors.reversed())!.draw(
        in: NSBezierPath(roundedRect: NSRect(x: 212, y: 380, width: 600, height: 380), xRadius: 26, yRadius: 26),
        angle: -60
    )

    // Pointer
    let pointer = NSBezierPath()
    let points: [(CGFloat, CGFloat)] = [(430, 700), (430, 446), (490, 500), (530, 414), (580, 438), (540, 522), (620, 530)]
    pointer.move(to: NSPoint(x: points[0].0, y: points[0].1))
    points.dropFirst().forEach { pointer.line(to: NSPoint(x: $0.0, y: $0.1)) }
    pointer.close()
    pointer.lineJoinStyle = .round
    pointer.lineWidth = 22
    NSColor.white.set()
    pointer.stroke()
    pointer.fill()

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

func write(_ data: Data, _ path: String) throws {
    let url = root.appending(path: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

let info = "\"info\": { \"author\": \"xcode\", \"version\": 1 }"
let blue = [NSColor(red: 0.20, green: 0.52, blue: 1, alpha: 1), NSColor(red: 0.10, green: 0.20, blue: 0.72, alpha: 1)]
let dark = [NSColor(red: 0.26, green: 0.30, blue: 0.38, alpha: 1), NSColor(red: 0.08, green: 0.10, blue: 0.15, alpha: 1)]

let phone = "PhoneApp/Assets.xcassets/"
try write(draw(size: 1024, inset: 0, rounded: false, colors: blue), phone + "AppIcon.appiconset/icon.png")
try write(Data("""
{ "images": [{ "filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" }], \(info) }
""".utf8), phone + "AppIcon.appiconset/Contents.json")
try write(Data("{ \(info) }".utf8), phone + "Contents.json")

let host = "HostApp/Assets.xcassets/"
var images: [String] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon-\(points)@\(scale)x.png"
        try write(draw(size: points * scale, inset: 0.1, rounded: true, colors: dark), host + "AppIcon.appiconset/" + name)
        images.append("{ \"filename\": \"\(name)\", \"idiom\": \"mac\", \"scale\": \"\(scale)x\", \"size\": \"\(points)x\(points)\" }")
    }
}
try write(Data("{ \"images\": [\(images.joined(separator: ", "))], \(info) }".utf8), host + "AppIcon.appiconset/Contents.json")
try write(Data("{ \(info) }".utf8), host + "Contents.json")
