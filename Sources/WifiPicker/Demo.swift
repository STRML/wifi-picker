import AppKit
import os
import SwiftUI
import WifiPickerCore

// SwiftUI hover follows only the real cursor, so a recording names the hovered row itself.
@MainActor @Observable final class DemoHover { var ssid: String? }

struct CellFrames: Equatable {
    let column: String
    let window: CGRect
    let grid: CGRect
}

struct CellFramesKey: PreferenceKey {
    static let defaultValue: [String: CellFrames] = [:]
    static func reduce(value: inout [String: CellFrames], nextValue: () -> [String: CellFrames]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension EnvironmentValues {
    @Entry var demoHover: DemoHover? = nil
    @Entry var captureCellFrames = false
}

extension View {
    @ViewBuilder
    func captureCellFrames(using dumper: FrameDumper?) -> some View {
        if let dumper {
            environment(\.captureCellFrames, true).onPreferenceChange(CellFramesKey.self) { dumper.update($0) }
        } else {
            self
        }
    }
}

@MainActor
final class FrameDumper {
    private let handle: FileHandle?
    private let iso = ISO8601DateFormatter()
    private var pass = 0
    private var latest: [String: CellFrames] = [:]

    init(path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)
    }
    func update(_ frames: [String: CellFrames]) {
        latest = frames
        write("layout", frames)
    }
    func scanFinished() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if let self { write("scan-finished", latest) }
        }
    }
    private func write(_ reason: String, _ frames: [String: CellFrames]) {
        let cells = frames.sorted {
            ($0.value.window.minY, $0.value.window.minX, $0.key) < ($1.value.window.minY, $1.value.window.minX, $1.key)
        }.map { ssid, frame -> [String: Any] in [
            "ssid": ssid, "column": frame.column, "x": frame.window.minX, "y": frame.window.minY,
            "width": frame.window.width, "height": frame.window.height,
            "gridX": frame.grid.minX, "gridY": frame.grid.minY,
        ] }
        pass += 1
        let obj: [String: Any] = ["pass": pass, "reason": reason, "time": iso.string(from: Date()), "cells": cells]
        guard var data = try? JSONSerialization.data(withJSONObject: obj, options: .sortedKeys) else { return }
        data.append(0x0A)
        try? handle?.write(contentsOf: data)
    }
}

final class DemoEnvironment: PickerEnvironment, @unchecked Sendable {
    static let current = "The LAN Before Time"
    static let tourTarget = "Wu-Tang LAN"
    static let stats = LinkStats(
        rssi: -44, noise: -93, channel: 149, band: "5 GHz", width: "80 MHz",
        standard: "Wi-Fi 6", txRate: 1201, ipv4: "10.0.0.42", router: "10.0.0.1"
    )
    static let joinedStats = LinkStats(
        rssi: -48, noise: -92, channel: 36, band: "5 GHz", width: "160 MHz",
        standard: "Wi-Fi 7", txRate: 2402, ipv4: "10.36.0.9", router: "10.36.0.1"
    )
    // Fake networks for --demo screenshots so no real location leaks.
    static let initialSamples: [ScanSample] = [
        s("Dave's iPhone 47", -58, true), s("Grandma's Galaxy Fold", -71), s("Hotspot of Last Resort", -80),
        s(current, -44, true), s("Pretty Fly for a Wi-Fi", -61, true), s("Bill Wi the Science Fi", -67, true),
        s(tourTarget, -74, true), s("FBI Surveillance Van 3", -52), s("Abraham Linksys", -63),
        s("It Hurts When IP", -66), s("Silence of the LANs", -70), s("Get Off My LAN", -73),
        s("Router? I Hardly Know Her", -77), s("Free Public WiFi (Trust Me)", -79, false, false),
        s("404 Network Unavailable", -85),
    ]
    private static func s(_ ssid: String, _ rssi: Int, _ known: Bool = false, _ secure: Bool = true) -> ScanSample {
        ScanSample(ssid: ssid, bssid: "", rssi: rssi, secure: secure, known: known)
    }

    let events: AsyncStream<PickerEnvironmentEvent>
    let initialLocationAccess: LocationAccess = .granted
    private let sink: AsyncStream<PickerEnvironmentEvent>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: (
        iface: InterfaceState(powerOn: true, ssid: current, rssi: -44), samples: initialSamples, stats: stats
    ))
    private let latency: Duration

    init(latency: Duration = .zero) {
        self.latency = latency
        (events, sink) = AsyncStream.makeStream(of: PickerEnvironmentEvent.self, bufferingPolicy: .unbounded)
    }

    func start() { emitDemo() }
    func refreshCache() { emitDemo() }
    @MainActor func requestLocationIfNeeded() {}
    func setLive(_ on: Bool) { sink.yield(.stats(on ? state.withLock(\.stats) : nil)) }
    func cachedSamples() async -> [ScanSample] {
        emitDemo()
        return state.withLock(\.samples)
    }
    func scan() {
        sink.yield(.scanStarted)
        afterLatency { [self] in
            if latency > .zero {
                let deltas = [14, -12, 18, -16]
                state.withLock {
                    $0.samples = Self.initialSamples.enumerated().map { index, sample in
                        var updated = sample
                        updated.rssi = sample.ssid == Self.tourTarget ? -48
                            : (sample.ssid == Self.current
                                ? sample.rssi : max(-88, min(-46, sample.rssi + deltas[index % 4])))
                        return updated
                    } + [Self.s("Martin Router King", -57)]
                }
            }
            emitDemo()
            sink.yield(.scanFinished(failed: false))
        }
    }
    func setPower(_ on: Bool) {
        let iface = InterfaceState(powerOn: on, ssid: on ? Self.current : nil, rssi: on ? -44 : nil)
        state.withLock { $0 = (iface, $0.samples, Self.stats) }
        sink.yield(.powerChanged(iface))
        if !on { sink.yield(.stats(nil)) }
    }
    func join(ssid: String, password: String?, secure: Bool) {
        afterLatency { [self] in
            let iface = InterfaceState(powerOn: true, ssid: ssid, rssi: -48)
            state.withLock { $0 = (iface, $0.samples, Self.joinedStats) }
            sink.yield(.interface(iface))
            sink.yield(.stats(Self.joinedStats))
            sink.yield(.joinFinished(ssid: ssid, outcome: .connected))
        }
    }
    private func afterLatency(_ work: @escaping @Sendable () -> Void) {
        guard latency > .zero else { return work() }
        Task { [latency] in
            try? await Task.sleep(for: latency)
            work()
        }
    }
    private func emitDemo() {
        let cur = state.withLock { $0 }
        sink.yield(.interface(cur.iface))
        sink.yield(.samples(cur.samples))
    }
}

@MainActor
struct DemoTour {
    static let latency: Duration = .milliseconds(1500)
    static let scale: CGFloat = 2
    let model: PickerModel
    let panel: PickerPanel
    let directory: String
    let hover: DemoHover

    func run() async {
        guard let view = panel.contentView else { Self.fail("the panel has no content view") }
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        await pause(400)
        let start = ContinuousClock.now
        var pos = CGPoint(x: 535, y: -18)
        var pressed = false
        var log: [String] = []
        var renderRep: NSBitmapImageRep?
        var lastPixels: [UInt8] = []
        var lastSize = (0, 0)
        func recordPointer() {
            let ms = Int((ContinuousClock.now - start) / .milliseconds(1))
            log.append("\(ms) \(Double(pos.x)) \(Double(pos.y)) \(pressed ? 1 : 0)")
        }
        func capture(milliseconds: Int) throws {
            let size = view.bounds.size
            let w = Int(size.width * Self.scale)
            let h = Int(size.height * Self.scale)
            guard w > 0, h > 0 else { return }
            if renderRep?.pixelsWide != w || renderRep?.pixelsHigh != h {
                renderRep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                )
            }
            guard let rep = renderRep, let bytes = rep.bitmapData else { return }
            let n = rep.bytesPerRow * h
            guard n > 0 else { return }
            memset(bytes, 0, n)
            rep.size = size
            view.cacheDisplay(in: view.bounds, to: rep)
            if (w, h, n) == (lastSize.0, lastSize.1, lastPixels.count),
               lastPixels.withUnsafeBytes({ $0.baseAddress.map { memcmp($0, bytes, n) == 0 } ?? false }) { return }
            if lastPixels.count != n { lastPixels = [UInt8](repeating: 0, count: n) }
            lastPixels.withUnsafeMutableBytes { if let dst = $0.baseAddress { memcpy(dst, bytes, n) } }
            lastSize = (w, h)
            guard let png = rep.representation(using: .png, properties: [:]) else { return }
            try png.write(to: dir.appendingPathComponent(String(format: "%06d.png", milliseconds)))
        }
        func move(to target: CGPoint, over duration: Duration) async {
            let origin = pos
            let began = ContinuousClock.now
            while pos != target {
                let t = min(1, (ContinuousClock.now - began) / duration)
                let e = t * t * (3 - 2 * t)
                pos = t == 1 ? target : CGPoint(
                    x: origin.x + (target.x - origin.x) * e, y: origin.y + (target.y - origin.y) * e
                )
                recordPointer()
                hover.ssid = cells.first { $0.frame.contains(pos) }?.ssid
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        func click() async {
            for down in [true, false] {
                pressed = down
                recordPointer()
                let loc = NSPoint(x: pos.x, y: panel.frame.height - pos.y)
                if let ev = NSEvent.mouseEvent(
                    with: down ? .leftMouseDown : .leftMouseUp, location: loc, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: down ? 1 : 0
                ) { panel.sendEvent(ev) }
                if down { try? await Task.sleep(for: .milliseconds(120)) }
            }
        }
        recordPointer()
        let recording = Task {
            while !Task.isCancelled {
                try capture(milliseconds: Int((ContinuousClock.now - start) / .milliseconds(1)))
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        await pause(700)
        await move(to: CGPoint(x: 676, y: 29), over: .milliseconds(600))
        await pause(200)
        await click()
        await pause(250)
        require(model.scanning, "the rescan click missed")
        guard let targetCell = cells.first(where: { $0.ssid == DemoEnvironment.tourTarget }) else {
            Self.fail("\(DemoEnvironment.tourTarget) is not in the grid")
        }
        await move(to: CGPoint(x: targetCell.frame.midX, y: targetCell.frame.midY), over: .milliseconds(900))
        await pause(2000)
        await click()
        await pause(100)
        require(model.joiningSSID == DemoEnvironment.tourTarget, "the click on \(DemoEnvironment.tourTarget) missed")
        await pause(2400)
        require(model.interface.ssid == DemoEnvironment.tourTarget, "the join did not finish")
        recording.cancel()
        do {
            try await recording.value
            try (log.joined(separator: "\n") + "\n").write(
                to: dir.appendingPathComponent("pointer.txt"), atomically: true, encoding: .utf8
            )
        } catch { Self.fail("recording failed: \(error)") }
        NSApp.terminate(nil)
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("record-tour: \(message)\n".utf8))
        exit(1)
    }
    private var cells: [(ssid: String, frame: CGRect)] {
        let y0 = Metrics.headerHeight + Metrics.separatorHeight + Metrics.gridVerticalInset + Metrics.columnHeaderHeight
        let pitchX = Metrics.cellWidth + Metrics.columnSpacing
        return model.columns.enumerated().flatMap { col, column in
            column.slots.enumerated().map { row, ssid in
                (ssid, CGRect(
                    x: Metrics.gridInset + CGFloat(col) * pitchX, y: y0 + CGFloat(row) * Metrics.rowPitch,
                    width: Metrics.cellWidth, height: Metrics.cellHeight
                ))
            }
        }
    }
    private func require(_ condition: Bool, _ message: String) { if !condition { Self.fail(message) } }
    private func pause(_ ms: Int) async {
        require(model.isOpen, "the panel is not open")
        try? await Task.sleep(for: .milliseconds(ms))
        require(model.isOpen, "the panel closed during the tour")
    }
}
