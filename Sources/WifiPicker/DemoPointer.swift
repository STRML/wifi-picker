import AppKit
import SwiftUI

// SwiftUI hover follows only the real cursor, so a recording names the hovered row itself.
@MainActor
@Observable
final class DemoHover {
    var ssid: String?
}

private struct DemoHoverKey: EnvironmentKey {
    static let defaultValue: DemoHover? = nil
}

extension EnvironmentValues {
    var demoHover: DemoHover? {
        get { self[DemoHoverKey.self] }
        set { self[DemoHoverKey.self] = newValue }
    }
}

// Moves an imaginary mouse over the panel. Clicks go straight to the panel, so the real cursor stays put.
// Points use the panel's top-left origin. Every position is logged as "<milliseconds> <x> <y> <pressed>".
@MainActor
final class DemoPointer {
    private static let step: Duration = .milliseconds(16)

    private let window: NSWindow
    private let start: ContinuousClock.Instant
    private let onMove: (CGPoint) -> Void
    private var position: CGPoint
    private var pressed = false
    private var log: [String] = []

    init(window: NSWindow, at position: CGPoint, start: ContinuousClock.Instant, onMove: @escaping (CGPoint) -> Void) {
        self.window = window
        self.position = position
        self.start = start
        self.onMove = onMove
        record()
    }

    func move(to target: CGPoint, over duration: Duration) async {
        let origin = position
        let began = ContinuousClock.now
        while position != target {
            let progress = min(1, (ContinuousClock.now - began) / duration)
            let eased = progress * progress * (3 - 2 * progress)
            position = progress == 1 ? target : CGPoint(
                x: origin.x + (target.x - origin.x) * eased,
                y: origin.y + (target.y - origin.y) * eased
            )
            record()
            onMove(position)
            try? await Task.sleep(for: Self.step)
        }
    }

    func click() async {
        pressed = true
        record()
        send(.leftMouseDown)
        try? await Task.sleep(for: .milliseconds(120))
        pressed = false
        record()
        send(.leftMouseUp)
    }

    func writeLog(to url: URL) throws {
        try (log.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func record() {
        let elapsed = Int((ContinuousClock.now - start) / .milliseconds(1))
        log.append("\(elapsed) \(Double(position.x)) \(Double(position.y)) \(pressed ? 1 : 0)")
    }

    private func send(_ type: NSEvent.EventType) {
        let location = NSPoint(x: position.x, y: window.frame.height - position.y)
        guard let event = NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0
        ) else { return }
        window.sendEvent(event)
    }
}
