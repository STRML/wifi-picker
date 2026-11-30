import AppKit
import WifiPickerCore

// Plays a fixed script against the demo networks and records it for scripts/make-animation.sh.
@MainActor
struct DemoTour {
    static let latency: Duration = .milliseconds(1500)

    let model: PickerModel
    let recorder: PanelRecorder

    func run() async {
        let recording = Task { try await recorder.run() }
        await play()
        require(model.interface.ssid == DemoNetworks.tourTarget, "the join did not finish")
        recording.cancel()
        if case .failure(let error) = await recording.result {
            Self.fail("recording failed: \(error)")
        }
        NSApp.terminate(nil)
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("record-tour: \(message)\n".utf8))
        exit(1)
    }

    private func require(_ condition: Bool, _ message: String) {
        if !condition { Self.fail(message) }
    }

    private func play() async {
        await pause(1500)
        model.rescan()
        await pause(3000)
        for direction: MoveDirection in [.down, .right, .down, .down, .down] {
            _ = model.handleKey(.arrow(direction))
            await pause(350)
        }
        require(model.focusedSSID == DemoNetworks.tourTarget, "the arrow keys did not reach \(DemoNetworks.tourTarget)")
        await pause(500)
        _ = model.handleKey(.confirm)
        await pause(4000)
    }

    private func pause(_ milliseconds: Int) async {
        require(model.isOpen, "the panel is not open")
        try? await Task.sleep(for: .milliseconds(milliseconds))
        require(model.isOpen, "the panel closed during the tour")
    }
}
