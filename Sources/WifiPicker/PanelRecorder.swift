import AppKit

// Writes the panel's own drawing to <directory>/<milliseconds>.png whenever it changes.
@MainActor
final class PanelRecorder {
    static let scale: CGFloat = 2
    private static let interval: Duration = .milliseconds(80)
    private static let firstPaint: Duration = .milliseconds(400)

    private let directory: URL
    private let view: NSView
    private var lastFrame: Data?

    init(directory: String, view: NSView) {
        self.directory = URL(fileURLWithPath: directory, isDirectory: true)
        self.view = view
    }

    func run() async throws {
        try await Task.sleep(for: Self.firstPaint)
        let clock = ContinuousClock()
        let start = clock.now
        while !Task.isCancelled {
            let elapsed = (clock.now - start) / .milliseconds(1)
            try capture(milliseconds: Int(elapsed))
            try? await Task.sleep(for: Self.interval)
        }
    }

    private func capture(milliseconds: Int) throws {
        guard let frame = render(), frame != lastFrame else { return }
        lastFrame = frame
        try frame.write(to: directory.appendingPathComponent(String(format: "%06d.png", milliseconds)))
    }

    private func render() -> Data? {
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * Self.scale), pixelsHigh: Int(size.height * Self.scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}
