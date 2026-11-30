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
        recording.cancel()
        if case .failure(let error) = await recording.result {
            fatalError("recording failed: \(error)")
        }
        NSApp.terminate(nil)
    }

    private func play() async {
        await pause(1500)
        model.rescan()
        await pause(3000)
        for direction: MoveDirection in [.down, .right, .down, .down, .down] {
            _ = model.handleKey(.arrow(direction))
            await pause(350)
        }
        await pause(500)
        _ = model.handleKey(.confirm)
        await pause(4000)
    }

    private func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}
