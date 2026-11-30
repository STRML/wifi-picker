import AppKit

// Writes the panel's own drawing to <directory>/<milliseconds>.png whenever it changes.
@MainActor
final class PanelRecorder {
    static let scale: CGFloat = 2
    private static let interval: Duration = .milliseconds(40)

    let directory: URL
    let window: NSWindow
    private let view: NSView
    private var lastPixels: Data?

    init(directory: String, window: NSWindow, view: NSView) {
        self.directory = URL(fileURLWithPath: directory, isDirectory: true)
        self.window = window
        self.view = view
    }

    func run(from start: ContinuousClock.Instant) async throws {
        while !Task.isCancelled {
            let elapsed = (ContinuousClock.now - start) / .milliseconds(1)
            try capture(milliseconds: Int(elapsed))
            try? await Task.sleep(for: Self.interval)
        }
    }

    private func capture(milliseconds: Int) throws {
        guard let rep = render(), let bytes = rep.bitmapData else { return }
        let pixels = Data(bytes: bytes, count: rep.bytesPerRow * rep.pixelsHigh)
        guard pixels != lastPixels, let png = rep.representation(using: .png, properties: [:]) else { return }
        lastPixels = pixels
        try png.write(to: directory.appendingPathComponent(String(format: "%06d.png", milliseconds)))
    }

    private func render() -> NSBitmapImageRep? {
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * Self.scale), pixelsHigh: Int(size.height * Self.scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
}
