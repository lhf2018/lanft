import AppKit

guard CommandLine.arguments.count == 2 else {
    fputs("usage: swift GenerateIcon.swift <output.png>\n", stderr)
    exit(2)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let size = 1024

func color(_ red: Int, _ green: Int, _ blue: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        calibratedRed: CGFloat(red) / 255,
        green: CGFloat(green) / 255,
        blue: CGFloat(blue) / 255,
        alpha: alpha
    )
}

guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fatalError("unable to create icon bitmap")
}

NSGraphicsContext.saveGraphicsState()
guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fatalError("unable to create icon graphics context")
}
NSGraphicsContext.current = context
context.cgContext.setShouldAntialias(true)
context.cgContext.clear(CGRect(x: 0, y: 0, width: size, height: size))

let backgroundRect = NSRect(x: 64, y: 64, width: 896, height: 896)
let background = NSBezierPath(roundedRect: backgroundRect, xRadius: 210, yRadius: 210)

NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = color(2, 8, 18, 0.58)
shadow.shadowBlurRadius = 46
shadow.shadowOffset = NSSize(width: 0, height: -18)
shadow.set()
color(15, 20, 25).setFill()
background.fill()
NSGraphicsContext.restoreGraphicsState()

let backgroundGradient = NSGradient(colors: [
    color(15, 20, 25),
    color(22, 34, 53),
    color(24, 31, 51)
])!
backgroundGradient.draw(in: background, angle: 52)

NSGraphicsContext.saveGraphicsState()
background.addClip()
let cyanGlow = NSGradient(colors: [color(61, 214, 198, 0.34), color(61, 214, 198, 0)])!
cyanGlow.draw(in: background, relativeCenterPosition: NSPoint(x: -0.72, y: 0.68))
let blueGlow = NSGradient(colors: [color(91, 140, 255, 0.36), color(91, 140, 255, 0)])!
blueGlow.draw(in: background, relativeCenterPosition: NSPoint(x: 0.72, y: -0.68))
NSGraphicsContext.restoreGraphicsState()

color(255, 255, 255, 0.11).setStroke()
background.lineWidth = 3
background.stroke()

func drawDevice(rect: NSRect, accent: NSColor) {
    let device = NSBezierPath(roundedRect: rect, xRadius: 68, yRadius: 68)
    color(6, 12, 24, 0.74).setFill()
    device.fill()
    accent.setStroke()
    device.lineWidth = 22
    device.stroke()

    let screen = NSBezierPath(
        roundedRect: rect.insetBy(dx: 46, dy: 58),
        xRadius: 32,
        yRadius: 32
    )
    color(255, 255, 255, 0.07).setFill()
    screen.fill()

    let indicator = NSBezierPath(ovalIn: NSRect(x: rect.midX - 9, y: rect.minY + 27, width: 18, height: 18))
    accent.setFill()
    indicator.fill()
}

drawDevice(rect: NSRect(x: 176, y: 272, width: 308, height: 480), accent: color(61, 214, 198))
drawDevice(rect: NSRect(x: 540, y: 272, width: 308, height: 480), accent: color(91, 140, 255))

let transferCircle = NSBezierPath(ovalIn: NSRect(x: 354, y: 354, width: 316, height: 316))
let circleGradient = NSGradient(colors: [color(61, 214, 198), color(91, 140, 255)])!
circleGradient.draw(in: transferCircle, angle: -35)
color(255, 255, 255, 0.24).setStroke()
transferCircle.lineWidth = 5
transferCircle.stroke()

func drawArrow(from start: NSPoint, to end: NSPoint, direction: CGFloat) {
    let path = NSBezierPath()
    path.lineWidth = 23
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.move(to: start)
    path.line(to: end)
    path.move(to: end)
    path.line(to: NSPoint(x: end.x - direction * 42, y: end.y + 40))
    path.move(to: end)
    path.line(to: NSPoint(x: end.x - direction * 42, y: end.y - 40))
    color(247, 251, 255).setStroke()
    path.stroke()
}

drawArrow(from: NSPoint(x: 430, y: 558), to: NSPoint(x: 594, y: 558), direction: 1)
drawArrow(from: NSPoint(x: 594, y: 466), to: NSPoint(x: 430, y: 466), direction: -1)

NSGraphicsContext.restoreGraphicsState()

guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("unable to encode icon PNG")
}
try pngData.write(to: outputURL, options: .atomic)
