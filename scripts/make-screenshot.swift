// Draws a macOS menu bar, wallpaper and mouse pointer around `--record-tour` panel frames.
//   make-screenshot.swift still|tour <recording dir> <out>
import AppKit
import ImageIO

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 3, ["still", "tour"].contains(args[0]) else {
    fatalError("usage: make-screenshot.swift still|tour <dir> <out>")
}
let isStill = args[0] == "still"
let pngs = try FileManager.default.contentsOfDirectory(atPath: args[1]).filter { $0.hasSuffix(".png") }.sorted()
guard let firstName = pngs.first else { fatalError("no frames in \(args[1])") }
let frames: [(ms: Int, img: CGImage)] = (isStill ? [firstName] : pngs).map { name in
    let url = URL(fileURLWithPath: "\(args[1])/\(name)") as CFURL
    guard let ms = Int(name.dropLast(4)), let src = CGImageSourceCreateWithURL(url, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("bad frame \(name)") }
    return (ms, img)
}
let scale: CGFloat = 2, barH = 24 * scale, panelLeft: CGFloat = 530, panelTop = barH + 13
let maxW = CGFloat(frames.map(\.img.width).max()!), maxH = CGFloat(frames.map(\.img.height).max()!)
let canvas = NSSize(width: panelLeft + maxW + 46, height: panelTop + maxH + 122)
let bounds = NSRect(origin: .zero, size: canvas), cw = Int(canvas.width), ch = Int(canvas.height)

@Sendable func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(red: r, green: g, blue: b, alpha: a)
}
@Sendable func makeBitmap(from src: [UInt8]? = nil) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: cw, pixelsHigh: ch, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    if let src { _ = src.withUnsafeBytes { memcpy(rep.bitmapData!, $0.baseAddress!, $0.count) } }
    return rep
}
@Sendable func drawOn(_ rep: NSBitmapImageRep, _ body: (CGContext) -> Void) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
    NSBezierPath(roundedRect: bounds, xRadius: 28, yRadius: 28).addClip()
    body(NSGraphicsContext.current!.cgContext)
    NSGraphicsContext.restoreGraphicsState()
}
@Sendable func bytesOf(_ rep: NSBitmapImageRep) -> [UInt8] {
    Array(UnsafeBufferPointer(start: rep.bitmapData!, count: rep.bytesPerRow * ch))
}
@Sendable func writePNG(_ rep: NSBitmapImageRep, to path: String) throws {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let img = rep.cgImage, let dst = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dst, img, nil)
    guard CGImageDestinationFinalize(dst) else { throw CocoaError(.fileWriteUnknown) }
}
func symbol(_ name: String, _ size: CGFloat, _ w: NSFont.Weight = .regular) -> NSImage {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: w).applying(.init(paletteColors: [.white]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
}
func drawIcon(_ img: NSImage, cx: CGFloat) {
    let rect = NSRect(
        x: cx - img.size.width / 2, y: canvas.height - (barH + img.size.height) / 2,
        width: img.size.width, height: img.size.height
    )
    img.draw(in: rect)
}
@discardableResult func drawText(_ text: String, x: CGFloat, bold: Bool = false, right: Bool = false) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 13 * scale, weight: bold ? .bold : .medium)
    let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
    let sz = attr.size()
    attr.draw(at: NSPoint(x: right ? x - sz.width : x, y: canvas.height - (barH + sz.height) / 2))
    return sz.width
}
@Sendable func drawPanel(_ img: CGImage, in cg: CGContext) {
    let frame = NSRect(
        x: panelLeft, y: canvas.height - panelTop - CGFloat(img.height),
        width: CGFloat(img.width), height: CGFloat(img.height)
    )
    let outline = NSBezierPath(roundedRect: frame, xRadius: 12 * scale, yRadius: 12 * scale)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 20 * scale, color: rgba(0, 0, 0, 0.55).cgColor)
    rgba(0.196, 0.196, 0.196).setFill()
    outline.fill()
    cg.restoreGState()
    cg.saveGState()
    outline.addClip()
    cg.draw(img, in: frame)
    cg.restoreGState()
    rgba(1, 1, 1, 0.18).setStroke()
    outline.lineWidth = scale
    outline.stroke()
}
@Sendable func drawPointer(_ pos: CGPoint, pressed: Bool) {
    let tip = NSPoint(x: panelLeft + pos.x * scale, y: canvas.height - panelTop - pos.y * scale)
    let sz = scale * 1.35, arrow = NSBezierPath()
    if pressed {
        rgba(1, 1, 1, 0.35).setFill()
        NSBezierPath(ovalIn: NSRect(x: tip.x - 26, y: tip.y - 26, width: 52, height: 52)).fill()
    }
    let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, -17), (4, -13.2), (6.6, -19.2), (9.2, -18.1), (6.6, -12.2), (12, -12)]
    for (i, p) in pts.enumerated() {
        let v = NSPoint(x: tip.x + p.0 * sz, y: tip.y + p.1 * sz)
        i == 0 ? arrow.move(to: v) : arrow.line(to: v)
    }
    arrow.close()
    (arrow.lineJoinStyle, arrow.lineWidth) = (.round, 2 * scale)
    rgba(1, 1, 1).setStroke()
    arrow.stroke()
    rgba(0, 0, 0).setFill()
    arrow.fill()
}
let baseRep = makeBitmap(), wifi = symbol("wifi", 14 * scale, .semibold), pillY = canvas.height - barH + 2 * scale
var wifiX: CGFloat = 0
func drawWifiHighlight() {
    rgba(1, 1, 1, 0.28).setFill()
    let pill = NSRect(x: wifiX - 16 * scale, y: pillY, width: 32 * scale, height: barH - 4 * scale)
    NSBezierPath(roundedRect: pill, xRadius: 6 * scale, yRadius: 6 * scale).fill()
    drawIcon(wifi, cx: wifiX)
}
drawOn(baseRep) { cg in
    let bg = NSGradient(colors: [rgba(0.06, 0.09, 0.30), rgba(0.30, 0.14, 0.52), rgba(0.86, 0.38, 0.42)])!
    bg.draw(in: bounds, angle: -35)
    let c = NSPoint(x: canvas.width * 0.18, y: canvas.height * 0.25)
    let glow = NSGradient(colors: [rgba(0.40, 0.75, 1.0, 0.45), rgba(0.40, 0.75, 1.0, 0)])!
    glow.draw(fromCenter: c, radius: 0, toCenter: c, radius: canvas.width * 0.45, options: [])
    rgba(0, 0, 0, 0.22).setFill()
    NSRect(x: 0, y: canvas.height - barH, width: canvas.width, height: barH).fill()
    var x: CGFloat = 42 * scale, r = canvas.width - 14 * scale
    drawIcon(symbol("apple.logo", 14 * scale, .semibold), cx: 20 * scale)
    for item in ["Finder", "File", "Edit", "View", "Go", "Window", "Help"] {
        x += drawText(item, x: x, bold: item == "Finder") + 20 * scale
    }
    r -= drawText("Thu Nov 20  9:41 AM", x: r, right: true) + 16 * scale
    let icons: [(String, NSFont.Weight, CGFloat)] = [("switch.2", .semibold, 18), ("battery.100percent", .regular, 22)]
    for (n, w, g) in icons {
        let img = symbol(n, 13 * scale, w)
        drawIcon(img, cx: r - img.size.width / 2)
        r -= img.size.width + g * scale
    }
    wifiX = r - wifi.size.width / 2
    if isStill {
        drawWifiHighlight()
        drawPanel(frames[0].img, in: cg)
    }
}
if isStill {
    try writePNG(baseRep, to: args[2])
    print("wrote \(args[2]) \(cw)x\(ch)")
    exit(0)
}
let lines = try String(contentsOfFile: "\(args[1])/pointer.txt", encoding: .utf8).split(separator: "\n")
let samples: [(Int, CGPoint, Bool)] = lines.map { l in
    let f = l.split(separator: " ").compactMap(Double.init)
    guard f.count == 4 else { fatalError("bad pointer line \(l)") }
    return (Int(f[0]), CGPoint(x: f[1], y: f[2]), f[3] == 1)
}
let pause = 500, move = 800, opening = 1460, tick = 33, target = samples[0].1, origin = CGPoint(x: -120, y: 300)
let out = { (ms: Int) in "\(args[2])/\(String(format: "%06d.png", ms))" }
let openTicks = [0] + Array(stride(from: pause, to: pause + move, by: tick)) + [pause + move]
var shots: [(panel: Int?, pos: CGPoint, pressed: Bool, out: String)] = openTicks.map { ms in
    let t = min(1, max(0, Double(ms - pause) / Double(move))), e = t * t * (3 - 2 * t)
    let pt = CGPoint(x: origin.x + (target.x - origin.x) * e, y: origin.y + (target.y - origin.y) * e)
    return (nil, pt, ms == pause + move, out(ms))
}
var prev: (Int, CGPoint, Bool)?
let endMs = max(frames.last!.ms, samples.last!.0)
for ms in Array(stride(from: 0, to: endMs, by: tick)) + [endMs] {
    let p = frames.last { $0.ms <= ms } ?? frames[0], s = samples.last { $0.0 <= ms } ?? samples[0]
    if let prev, prev == (p.ms, s.1, s.2) { continue }
    prev = (p.ms, s.1, s.2)
    shots.append((p.ms, s.1, s.2, out(opening + ms)))
}
let offRep = makeBitmap(from: bytesOf(baseRep)), lock = NSLock()
drawOn(offRep) { _ in drawIcon(wifi, cx: wifiX) }
drawOn(baseRep) { _ in drawWifiHighlight() }
let backdropOff = bytesOf(offRep), backdropOn = bytesOf(baseRep)
let usedSet = Set(shots.compactMap(\.panel))
let used = frames.filter { usedSet.contains($0.ms) }
var panelCache: [Int: [UInt8]] = [:], firstError: Error?
DispatchQueue.concurrentPerform(iterations: used.count) { i in
    autoreleasepool {
        let rep = makeBitmap(from: backdropOn)
        drawOn(rep) { drawPanel(used[i].img, in: $0) }
        lock.withLock { panelCache[used[i].ms] = bytesOf(rep) }
    }
}
let panels = panelCache
DispatchQueue.concurrentPerform(iterations: shots.count) { i in
    if lock.withLock({ firstError != nil }) { return }
    autoreleasepool {
        do {
            let s = shots[i], base = s.panel.map { panels[$0]! } ?? backdropOff
            let rep = (Thread.current.threadDictionary["rep"] as? NSBitmapImageRep) ?? makeBitmap()
            Thread.current.threadDictionary["rep"] = rep
            _ = base.withUnsafeBytes { memcpy(rep.bitmapData!, $0.baseAddress!, $0.count) }
            drawOn(rep) { _ in drawPointer(s.pos, pressed: s.pressed) }
            try writePNG(rep, to: s.out)
        } catch { lock.withLock { if firstError == nil { firstError = error } } }
    }
}
if let firstError { throw firstError }
for s in shots { print("wrote \(s.out) \(cw)x\(ch)") }
