import Foundation
import Observation

public enum PickerEnvironmentEvent: Sendable, Equatable {
    case samples([ScanSample]), cacheUpdated, interface(InterfaceState), powerChanged(InterfaceState)
    case locationAccess(LocationAccess), scanStarted, scanFinished(failed: Bool)
    case joinFinished(ssid: String, outcome: JoinOutcome), stats(LinkStats?)
}

public protocol PickerEnvironment: AnyObject, Sendable {
    var events: AsyncStream<PickerEnvironmentEvent> { get }
    var initialLocationAccess: LocationAccess { get }
    func start()
    func cachedSamples() async -> [ScanSample]
    @MainActor func requestLocationIfNeeded()
    func refreshCache()
    func scan()
    func setPower(_ on: Bool)
    func join(ssid: String, password: String?, secure: Bool)
    func setLive(_ on: Bool)
}

public struct PickerClock: Sendable {
    public var now: @Sendable () -> Date
    public var sleep: @Sendable (Duration) async throws -> Void
    public init(now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.now = now
        self.sleep = sleep
    }
    public static let live = PickerClock(now: { Date() }, sleep: { try await Task.sleep(for: $0) })
}

public struct PasswordRequest: Equatable, Sendable {
    public let ssid: String
    public let error: String?
    public init(ssid: String, error: String?) {
        self.ssid = ssid
        self.error = error
    }
}

public enum GridMode: Equatable, Sendable { case networks, locationNeeded(LocationAccess), wifiOff }
public enum PanelPhase: Equatable, Sendable { case closed, opening, open }
public enum ScanState: Equatable, Sendable { case idle, scanning, failed }
public enum PanelLifecycleEvent: Equatable, Sendable { case opened, layoutGrew, closed }
public enum JoinState: Equatable, Sendable {
    case idle, promptingPassword(ssid: String, error: String?)
    case joining(ssid: String, fromPasswordSheet: Bool), failed(ssid: String, message: String)
}

@MainActor
@Observable
public final class PickerModel {
    public static let cacheFreshness: TimeInterval = 120
    private var session = PickerSession()
    private var dimVersion: UInt64 = 0
    public private(set) var panelPhase: PanelPhase = .closed
    public private(set) var interface = InterfaceState(powerOn: true, ssid: nil, rssi: nil)
    public private(set) var pendingPower: Bool?
    public private(set) var access: LocationAccess
    public private(set) var scanState: ScanState = .idle
    public private(set) var joinState: JoinState = .idle
    public private(set) var focusedSSID: String?
    public private(set) var stats: LinkStats?
    @ObservationIgnored public var onPanelEvent: (@MainActor (PanelLifecycleEvent) -> Void)?
    @ObservationIgnored public var onScanFinished: (@MainActor () -> Void)?
    @ObservationIgnored private var _now: Date
    @ObservationIgnored private var lastCache: Date?
    @ObservationIgnored private var openGen: UInt64 = 0
    @ObservationIgnored private var openTask: Task<Bool, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private let env: any PickerEnvironment
    @ObservationIgnored private let clock: PickerClock

    public init(environment: any PickerEnvironment, clock: PickerClock = .live) {
        (env, self.clock, _now, access) = (environment, clock, clock.now(), environment.initialLocationAccess)
        Task { [weak self] in for await event in environment.events { self?.handle(event) } }
    }

    public var now: Date { _now }
    public var columns: [LayoutColumn] { session.columns }
    public var tallestColumnCount: Int { session.tallestColumnCount }
    public var isOpen: Bool { panelPhase == .open }
    public var displayedPower: Bool { pendingPower ?? interface.powerOn }
    public var canScan: Bool { access == .granted && interface.powerOn }
    public var canRescan: Bool { canScan && scanState != .scanning && joiningSSID == nil }
    public var scanning: Bool { scanState == .scanning }
    public var isBusy: Bool { scanState == .scanning || joiningSSID != nil }
    public var title: String { interface.powerOn ? (interface.ssid ?? "Wi-Fi") : "Wi-Fi" }
    public var mode: GridMode {
        access == .granted ? (interface.powerOn ? .networks : .wifiOff) : .locationNeeded(access)
    }
    public var joiningSSID: String? { if case .joining(let s, _) = joinState { s } else { nil } }
    public var statusIsError: Bool {
        if case .failed = joinState { true } else { joiningSSID == nil && scanState == .failed }
    }
    public var passwordRequest: PasswordRequest? {
        switch joinState {
        case .promptingPassword(let s, let e): PasswordRequest(ssid: s, error: e)
        case .joining(let s, true): PasswordRequest(ssid: s, error: nil)
        case .idle, .joining(_, false), .failed: nil
        }
    }
    public var statusLine: String {
        if case .joining(let s, _) = joinState { return "Joining \(s)…" }
        if case .failed(_, let m) = joinState { return m }
        if scanState == .failed { return "Scan failed" }
        if access != .granted { return "Location access needed" }
        if !interface.powerOn { return "Wi-Fi is off" }
        if scanState == .scanning { return "Scanning…" }
        return interface.ssid == nil ? "Not connected" : "Connected"
    }

    public func cell(for ssid: String) -> LayoutCell? {
        _ = dimVersion
        return session.cell(for: ssid, at: _now)
    }

    @discardableResult
    public func open() -> Task<Bool, Never> {
        if let existing = openTask { return existing }
        guard panelPhase == .closed else { return Task { false } }
        panelPhase = .opening
        openGen &+= 1
        let gen = openGen
        env.requestLocationIfNeeded()
        let task = Task { [weak self] in await self?.runOpen(gen: gen) ?? false }
        openTask = task
        return task
    }

    public func close() {
        guard panelPhase != .closed else { return }
        openGen &+= 1
        openTask?.cancel()
        clockTask?.cancel()
        (openTask, clockTask, stats, panelPhase) = (nil, nil, nil, .closed)
        session.close()
        env.setLive(false)
        // Keep an in-flight join alive across close so reopening still shows its progress.
        joinState = joiningSSID.map { .joining(ssid: $0, fromPasswordSheet: false) } ?? .idle
        onPanelEvent?(.closed)
    }

    public func rescan() { if canRescan { env.scan() } }
    public func moveFocus(_ direction: MoveDirection) { focusedSSID = session.move(from: focusedSSID, direction) }
    public func activateFocused() { if let focusedSSID { activate(focusedSSID) } }
    public func dismissPasswordRequest() { if case .promptingPassword = joinState { joinState = .idle } }
    public func requestLocation() { env.requestLocationIfNeeded() }
    public func setPower(_ on: Bool) {
        pendingPower = on
        env.setPower(on)
    }

    public func activate(_ ssid: String) {
        guard ssid != interface.ssid, passwordRequest == nil, joiningSSID == nil,
              let cell = cell(for: ssid), !cell.dimmed else { return }
        if JoinPolicy.needsPasswordUpFront(secure: cell.entry.secure, known: cell.entry.known) {
            joinState = .promptingPassword(ssid: ssid, error: nil)
            return
        }
        joinState = .joining(ssid: ssid, fromPasswordSheet: false)
        env.join(ssid: ssid, password: nil, secure: cell.entry.secure)
    }

    public func submitPassword(_ password: String) {
        guard case .promptingPassword(let ssid, _) = joinState, !password.isEmpty else { return }
        joinState = .joining(ssid: ssid, fromPasswordSheet: true)
        env.join(ssid: ssid, password: password, secure: true)
    }

    public func handleKey(_ key: PanelKey) -> Bool {
        if case .escape = key {
            if case .promptingPassword = joinState { joinState = .idle } else { close() }
            return true
        }
        guard passwordRequest == nil else { return false }
        if case .arrow(let direction) = key { moveFocus(direction) } else { activateFocused() }
        return true
    }

    private func runOpen(gen: UInt64) async -> Bool {
        defer { if openGen == gen { openTask = nil } }
        let cached = await env.cachedSamples()
        guard !Task.isCancelled, panelPhase == .opening, openGen == gen else { return false }
        _now = clock.now()
        session.ingest(cached, at: _now)
        guard session.open(at: _now) else {
            panelPhase = .closed
            return false
        }
        (panelPhase, focusedSSID) = (.open, nil)
        if scanState == .failed { scanState = .idle }
        if joiningSSID == nil { joinState = .idle }
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled, (try? await clock.sleep(.seconds(5))) != nil, !Task.isCancelled {
                let old = _now
                _now = clock.now()
                if session.dimmingChanged(from: old, to: _now) { dimVersion &+= 1 }
            }
        }
        env.setLive(true)
        onPanelEvent?(.opened)
        if canRescan, lastCache.map({ _now.timeIntervalSince($0) > Self.cacheFreshness }) ?? true { env.scan() }
        return true
    }

    private func handle(_ event: PickerEnvironmentEvent) {
        switch event {
        case .samples(let samples):
            _now = clock.now()
            lastCache = _now
            let prev = session.tallestColumnCount
            session.ingest(samples, at: _now)
            if isOpen, session.tallestColumnCount > prev { onPanelEvent?(.layoutGrew) }
        case .cacheUpdated: lastCache = clock.now()
        case .interface(let s): apply(s, settled: false)
        case .powerChanged(let s): apply(s, settled: true)
        case .locationAccess(let a):
            access = a
            if a == .granted, isOpen { refreshAndRescan() }
        case .scanStarted: scanState = .scanning
        case .scanFinished(let failed):
            (lastCache, scanState) = (clock.now(), failed ? .failed : .idle)
            onScanFinished?()
        case .joinFinished(let ssid, let outcome):
            guard joiningSSID == ssid else { return }
            guard isOpen else {
                joinState = .idle
                return
            }
            joinState = switch outcome {
            case .connected: .idle
            case .needsPassword: .promptingPassword(ssid: ssid, error: nil)
            case .wrongPassword: .promptingPassword(ssid: ssid, error: "Wrong password")
            case .failed(let msg): .failed(ssid: ssid, message: msg)
            }
        case .stats(let value): stats = value
        }
    }

    private func apply(_ state: InterfaceState, settled: Bool) {
        let turnedOn = state.powerOn && !interface.powerOn
        if settled || pendingPower == state.powerOn { pendingPower = nil }
        interface = state
        if !state.powerOn {
            if scanState == .failed { scanState = .idle }
            if case .promptingPassword = joinState { joinState = .idle }
        }
        if turnedOn && isOpen { refreshAndRescan() }
    }

    private func refreshAndRescan() {
        env.refreshCache()
        rescan()
    }
}
