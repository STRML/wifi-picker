import Foundation
import os
import WifiPickerCore

final class DemoEnvironment: PickerEnvironment, @unchecked Sendable {
    let events: AsyncStream<PickerEnvironmentEvent>
    let initialLocationAccess: LocationAccess = .granted

    private struct State {
        var interface = InterfaceState(powerOn: true, ssid: DemoNetworks.current, rssi: -44)
        var samples = DemoNetworks.samples
        var stats = DemoNetworks.stats
    }

    private let continuation: AsyncStream<PickerEnvironmentEvent>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let latency: Duration

    init(latency: Duration = .zero) {
        self.latency = latency
        let pair = AsyncStream.makeStream(of: PickerEnvironmentEvent.self, bufferingPolicy: .unbounded)
        events = pair.stream
        continuation = pair.continuation
    }

    func start() {
        emitDemo()
    }

    func cachedSamples() async -> [ScanSample] {
        emitDemo()
        return snapshot.samples
    }

    @MainActor
    func requestLocationIfNeeded() {}

    func refreshCache() {
        emitDemo()
    }

    func scan() {
        continuation.yield(.scanStarted)
        afterLatency { [self] in
            if latency > .zero { state.withLock { $0.samples = DemoNetworks.rescanned } }
            emitDemo()
            continuation.yield(.scanFinished(failed: false))
        }
    }

    func setPower(_ on: Bool) {
        let interface = InterfaceState(
            powerOn: on,
            ssid: on ? DemoNetworks.current : nil,
            rssi: on ? -44 : nil
        )
        state.withLock {
            $0.interface = interface
            $0.stats = DemoNetworks.stats
        }
        continuation.yield(.powerChanged(interface))
        if !on { continuation.yield(.stats(nil)) }
    }

    func join(ssid: String, password: String?, secure: Bool) {
        afterLatency { [self] in
            let interface = InterfaceState(powerOn: true, ssid: ssid, rssi: -48)
            state.withLock {
                $0.interface = interface
                $0.stats = DemoNetworks.joinedStats
            }
            continuation.yield(.interface(interface))
            continuation.yield(.stats(DemoNetworks.joinedStats))
            continuation.yield(.joinFinished(ssid: ssid, outcome: .connected))
        }
    }

    func setLive(_ on: Bool) {
        continuation.yield(.stats(on ? snapshot.stats : nil))
    }

    private var snapshot: State { state.withLock { $0 } }

    private func afterLatency(_ work: @escaping @Sendable () -> Void) {
        guard latency > .zero else { return work() }
        Task { [latency] in
            try? await Task.sleep(for: latency)
            work()
        }
    }

    private func emitDemo() {
        let current = snapshot
        continuation.yield(.interface(current.interface))
        continuation.yield(.samples(current.samples))
    }
}
