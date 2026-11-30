// Draws a macOS menu bar and wallpaper with a panel frame from `--record-tour` under it.
// scripts/make-animation.sh runs this. All pairs in one call share a canvas that fits the tallest panel.
// An input of "closed" draws the desktop with no panel.
import AppKit

struct Shot {
    let panel: NSImage?
    let out: String

    var size: NSSize {
        guard let rep = panel?.representations.first else { return .zero }
        return NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard !args.isEmpty, args.count.isMultiple(of: 2) else {
    fatalError("usage: make-screenshot.swift (<panel.png>|closed <out.png>)...")
}
let shots = stride(from: 0, to: args.count, by: 2).map { index -> Shot in
    if args[index] == "closed" { return Shot(panel: nil, out: args[index + 1]) }
    guard let panel = NSImage(contentsOfFile: args[index]) else { fatalError("cannot read \(args[index])") }
    return Shot(panel: panel, out: args[index + 1])
}

let scale: CGFloat = 2
let panelSize = NSSize(width: shots.map(\.size.width).max()!, height: shots.map(\.size.height).max()!)
let barHeight = 24 * scale
let panelLeft: CGFloat = 530
let panelTopInset = barHeight + 13
let canvas = NSSize(width: panelLeft + panelSize.width + 46, height: panelTopInset + panelSize.height + 122)

let bounds = NSRect(origin: .zero, size: canvas)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(red: r, green: g, blue: b, alpha: a)
}

func drawWallpaper() {
    NSGradient(colors: [color(0.06, 0.09, 0.30), color(0.30, 0.14, 0.52), color(0.86, 0.38, 0.42)])!
        .draw(in: bounds, angle: -35)
    let glow = NSGradient(colors: [color(0.40, 0.75, 1.0, 0.45), color(0.40, 0.75, 1.0, 0)])!
    glow.draw(fromCenter: NSPoint(x: canvas.width * 0.18, y: canvas.height * 0.25), radius: 0,
              toCenter: NSPoint(x: canvas.width * 0.18, y: canvas.height * 0.25), radius: canvas.width * 0.45, options: [])
}

func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    return NSImage(size: base.size, flipped: false) { rect in
        base.draw(in: rect)
        NSColor.white.set()
        rect.fill(using: .sourceAtop)
        return true
    }
}

func drawSymbol(_ image: NSImage, centerX: CGFloat) {
    let y = canvas.height - barHeight / 2 - image.size.height / 2
    image.draw(in: NSRect(x: centerX - image.size.width / 2, y: y, width: image.size.width, height: image.size.height))
}

@discardableResult
func drawText(_ text: String, x: CGFloat, bold: Bool = false, alignRight: Bool = false) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 13 * scale, weight: bold ? .bold : .medium)
    let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
    let size = attributed.size()
    let originX = alignRight ? x - size.width : x
    attributed.draw(at: NSPoint(x: originX, y: canvas.height - barHeight / 2 - size.height / 2))
    return size.width
}

func drawMenuBar(highlightWifi: Bool) {
    color(0, 0, 0, 0.22).setFill()
    NSRect(x: 0, y: canvas.height - barHeight, width: canvas.width, height: barHeight).fill()

    var x: CGFloat = 20 * scale
    drawSymbol(symbol("apple.logo", size: 14 * scale, weight: .semibold), centerX: x)
    x += 22 * scale
    x += drawText("Finder", x: x, bold: true) + 20 * scale
    for item in ["File", "Edit", "View", "Go", "Window", "Help"] {
        x += drawText(item, x: x) + 20 * scale
    }

    var right = canvas.width - 14 * scale
    right -= drawText("Thu Nov 20  9:41 AM", x: right, alignRight: true) + 16 * scale
    let control = symbol("switch.2", size: 13 * scale, weight: .semibold)
    drawSymbol(control, centerX: right - control.size.width / 2)
    right -= control.size.width + 18 * scale
    let battery = symbol("battery.100percent", size: 13 * scale)
    drawSymbol(battery, centerX: right - battery.size.width / 2)
    right -= battery.size.width + 22 * scale

    let wifi = symbol("wifi", size: 14 * scale, weight: .semibold)
    let wifiCenter = right - wifi.size.width / 2
    if highlightWifi { drawHighlight(centerX: wifiCenter) }
    drawSymbol(wifi, centerX: wifiCenter)
}

func drawHighlight(centerX wifiCenter: CGFloat) {
    let pill = NSRect(x: wifiCenter - 16 * scale, y: canvas.height - barHeight + 2 * scale, width: 32 * scale, height: barHeight - 4 * scale)
    color(1, 1, 1, 0.28).setFill()
    NSBezierPath(roundedRect: pill, xRadius: 6 * scale, yRadius: 6 * scale).fill()
}

func drawPanel(_ shot: Shot) {
    guard let panel = shot.panel else { return }
    let top = canvas.height - panelTopInset
    let frame = NSRect(x: panelLeft, y: top - shot.size.height, width: shot.size.width, height: shot.size.height)
    let outline = NSBezierPath(roundedRect: frame, xRadius: 12 * scale, yRadius: 12 * scale)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0, 0, 0, 0.55)
    shadow.shadowBlurRadius = 20 * scale
    shadow.shadowOffset = NSSize(width: 0, height: -8 * scale)
    shadow.set()
    color(0.196, 0.196, 0.196).setFill()
    outline.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    outline.addClip()
    panel.draw(in: frame)
    NSGraphicsContext.restoreGraphicsState()
    color(1, 1, 1, 0.18).setStroke()
    outline.lineWidth = scale
    outline.stroke()
}

func render(_ shot: Shot) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSBezierPath(roundedRect: bounds, xRadius: 28, yRadius: 28).addClip()
    drawWallpaper()
    drawMenuBar(highlightWifi: shot.panel != nil)
    drawPanel(shot)
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: shot.out))
    print("wrote \(shot.out) \(Int(canvas.width))x\(Int(canvas.height))")
}

for shot in shots {
    try render(shot)
}
