// Draws a macOS menu bar, wallpaper and mouse pointer around the panel frames from `--record-tour`.
// scripts/make-animation.sh runs this. Output frames are named by their start time in milliseconds.
//   make-screenshot.swift still <recording dir> <out.png>
//   make-screenshot.swift tour <recording dir> <out dir>
import AppKit

struct Pointer {
    var position: CGPoint
    var pressed = false
}

struct Sample {
    let ms: Int
    let pointer: Pointer
}

struct PanelFrame {
    let ms: Int
    let image: NSImage

    var size: NSSize {
        guard let rep = image.representations.first else { return .zero }
        return NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
}

struct Shot {
    let panel: PanelFrame?
    let pointer: Pointer?
    let out: String
}

func loadFrames(_ directory: String) throws -> [PanelFrame] {
    try FileManager.default.contentsOfDirectory(atPath: directory).filter { $0.hasSuffix(".png") }.sorted().map { name in
        guard let ms = Int(name.dropLast(4)), let image = NSImage(contentsOfFile: "\(directory)/\(name)") else {
            fatalError("bad frame \(name)")
        }
        return PanelFrame(ms: ms, image: image)
    }
}

func loadSamples(_ directory: String) throws -> [Sample] {
    try String(contentsOfFile: "\(directory)/pointer.txt", encoding: .utf8).split(separator: "\n").map { line in
        let fields = line.split(separator: " ").compactMap { Double($0) }
        guard fields.count == 4 else { fatalError("bad pointer line \(line)") }
        return Sample(ms: Int(fields[0]), pointer: Pointer(position: CGPoint(x: fields[1], y: fields[2]), pressed: fields[3] == 1))
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 3, ["still", "tour"].contains(args[0]) else {
    fatalError("usage: make-screenshot.swift still|tour <recording dir> <out>")
}
let frames = try loadFrames(args[1])
guard let firstFrame = frames.first else { fatalError("no frames in \(args[1])") }
let canvasFrames = args[0] == "still" ? [firstFrame] : frames

let scale: CGFloat = 2
let panelSize = NSSize(width: canvasFrames.map(\.size.width).max()!, height: canvasFrames.map(\.size.height).max()!)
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

func drawPanel(_ panel: PanelFrame) {
    let top = canvas.height - panelTopInset
    let frame = NSRect(x: panelLeft, y: top - panel.size.height, width: panel.size.width, height: panel.size.height)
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
    panel.image.draw(in: frame)
    NSGraphicsContext.restoreGraphicsState()
    color(1, 1, 1, 0.18).setStroke()
    outline.lineWidth = scale
    outline.stroke()
}

func drawPointer(_ pointer: Pointer) {
    let tip = NSPoint(x: panelLeft + pointer.position.x * scale, y: canvas.height - panelTopInset - pointer.position.y * scale)
    if pointer.pressed {
        color(1, 1, 1, 0.35).setFill()
        NSBezierPath(ovalIn: NSRect(x: tip.x - 26, y: tip.y - 26, width: 52, height: 52)).fill()
    }
    let outline: [(CGFloat, CGFloat)] = [(0, 0), (0, -17), (4, -13.2), (6.6, -19.2), (9.2, -18.1), (6.6, -12.2), (12, -12)]
    let size = scale * 1.35
    let arrow = NSBezierPath()
    for (index, point) in outline.enumerated() {
        let vertex = NSPoint(x: tip.x + point.0 * size, y: tip.y + point.1 * size)
        index == 0 ? arrow.move(to: vertex) : arrow.line(to: vertex)
    }
    arrow.close()
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 2 * scale
    color(1, 1, 1).setStroke()
    arrow.stroke()
    color(0, 0, 0).setFill()
    arrow.fill()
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
    if let panel = shot.panel { drawPanel(panel) }
    if let pointer = shot.pointer { drawPointer(pointer) }
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: shot.out))
    print("wrote \(shot.out) \(Int(canvas.width))x\(Int(canvas.height))")
}

let openingPause = 500
let openingMove = 800
let openingClick = 160
let opening = openingPause + openingMove + openingClick
let tick = 33

func smooth(_ progress: Double) -> Double { progress * progress * (3 - 2 * progress) }

func openingShots(to target: CGPoint, in directory: String) -> [Shot] {
    let origin = CGPoint(x: -120, y: 300)
    let ticks = [0] + Array(stride(from: openingPause, to: openingPause + openingMove, by: tick)) + [openingPause + openingMove]
    return ticks.map { ms in
        let eased = smooth(min(1, max(0, Double(ms - openingPause) / Double(openingMove))))
        let position = CGPoint(x: origin.x + (target.x - origin.x) * eased, y: origin.y + (target.y - origin.y) * eased)
        let pressed = ms == openingPause + openingMove
        return Shot(panel: nil, pointer: Pointer(position: position, pressed: pressed), out: path(ms, in: directory))
    }
}

func path(_ ms: Int, in directory: String) -> String {
    directory + "/" + String(format: "%06d.png", ms)
}

func panelShots(_ samples: [Sample], in directory: String) -> [Shot] {
    var shots: [Shot] = []
    var previous: (Int, CGPoint, Bool)?
    let end = max(frames.last!.ms, samples.last!.ms)
    for ms in Array(stride(from: 0, to: end, by: tick)) + [end] {
        let panel = frames.last { $0.ms <= ms } ?? firstFrame
        let pointer = (samples.last { $0.ms <= ms } ?? samples[0]).pointer
        if let previous, previous == (panel.ms, pointer.position, pointer.pressed) { continue }
        previous = (panel.ms, pointer.position, pointer.pressed)
        shots.append(Shot(panel: panel, pointer: pointer, out: path(opening + ms, in: directory)))
    }
    return shots
}

if args[0] == "still" {
    try render(Shot(panel: firstFrame, pointer: nil, out: args[2]))
} else {
    let samples = try loadSamples(args[1])
    let shots = openingShots(to: samples[0].pointer.position, in: args[2]) + panelShots(samples, in: args[2])
    for shot in shots { try autoreleasepool { try render(shot) } }
}
