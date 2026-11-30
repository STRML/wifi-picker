import AppKit
import WifiPickerCore

// Plays a fixed mouse script against the demo networks and records it for scripts/make-animation.sh.
@MainActor
struct DemoTour {
    static let latency: Duration = .milliseconds(1500)
    private static let firstPaint = 400
    private static let statusItem = CGPoint(x: 535, y: -18)
    private static let rescanButton = CGPoint(x: 676, y: 29)

    let model: PickerModel
    let recorder: PanelRecorder
    let hover: DemoHover

    func run() async {
        await pause(Self.firstPaint)
        let start = ContinuousClock.now
        let pointer = DemoPointer(window: recorder.window, at: Self.statusItem, start: start) {
            hover.ssid = ssid(at: $0)
        }
        let recording = Task { try await recorder.run(from: start) }
        await play(pointer)
        require(model.interface.ssid == DemoNetworks.tourTarget, "the join did not finish")
        recording.cancel()
        do {
            try await recording.value
            try pointer.writeLog(to: recorder.directory.appendingPathComponent("pointer.txt"))
        } catch {
            Self.fail("recording failed: \(error)")
        }
        NSApp.terminate(nil)
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("record-tour: \(message)\n".utf8))
        exit(1)
    }

    private func play(_ pointer: DemoPointer) async {
        await pause(700)
        await pointer.move(to: Self.rescanButton, over: .milliseconds(600))
        await pause(200)
        await pointer.click()
        await pause(250)
        require(model.scanning, "the rescan click missed")
        await pointer.move(to: center(of: DemoNetworks.tourTarget), over: .milliseconds(900))
        await pause(2000)
        await pointer.click()
        await pause(100)
        require(model.joiningSSID == DemoNetworks.tourTarget, "the click on \(DemoNetworks.tourTarget) missed")
        await pause(2400)
    }

    private func center(of ssid: String) -> CGPoint {
        guard let cell = cells().first(where: { $0.ssid == ssid }) else { Self.fail("\(ssid) is not in the grid") }
        return CGPoint(x: cell.frame.midX, y: cell.frame.midY)
    }

    private func ssid(at point: CGPoint) -> String? {
        cells().first { $0.frame.contains(point) }?.ssid
    }

    private func cells() -> [(ssid: String, frame: CGRect)] {
        model.columns.enumerated().flatMap { index, column in
            column.slots.enumerated().map { row, ssid in (ssid, Self.cellFrame(column: index, row: row)) }
        }
    }

    private static func cellFrame(column: Int, row: Int) -> CGRect {
        CGRect(
            x: Metrics.gridInset + CGFloat(column) * (Metrics.cellWidth + Metrics.columnSpacing),
            y: Metrics.headerHeight + Metrics.separatorHeight + Metrics.gridVerticalInset
                + Metrics.columnHeaderHeight + CGFloat(row) * Metrics.rowPitch,
            width: Metrics.cellWidth,
            height: Metrics.cellHeight
        )
    }

    private func require(_ condition: Bool, _ message: String) {
        if !condition { Self.fail(message) }
    }

    private func pause(_ milliseconds: Int) async {
        require(model.isOpen, "the panel is not open")
        try? await Task.sleep(for: .milliseconds(milliseconds))
        require(model.isOpen, "the panel closed during the tour")
    }
}
