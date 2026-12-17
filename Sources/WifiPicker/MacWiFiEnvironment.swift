import CoreLocation
import CoreWLAN
import Foundation
import SystemConfiguration
import WifiPickerCore

private struct Box<T>: @unchecked Sendable { let value: T }

final class MacWiFiEnvironment: NSObject, CWEventDelegate, CLLocationManagerDelegate,
    PickerEnvironment, @unchecked Sendable
{
    let events: AsyncStream<PickerEnvironmentEvent>
    let initialLocationAccess: LocationAccess
    private let sink: AsyncStream<PickerEnvironmentEvent>.Continuation
    private let queue = DispatchQueue(label: "wifi-picker.service", qos: .userInitiated)
    private let scanQueue = DispatchQueue(label: "wifi-picker.scan", qos: .userInitiated)
    private let client = CWWiFiClient.shared()
    private let loc: CLLocationManager
    private lazy var store = SCDynamicStoreCreate(nil, "wifi-picker" as CFString, nil, nil)
    private var networks: [String: (network: CWNetwork, lastSeen: Date)] = [:]
    private var knownSSIDsCache: Set<String>?
    private var lastInterface: InterfaceState?
    private var scanning = false
    private var live = false

    @MainActor
    override init() {
        (events, sink) = AsyncStream.makeStream(of: PickerEnvironmentEvent.self, bufferingPolicy: .unbounded)
        loc = CLLocationManager()
        initialLocationAccess = Self.access(loc.authorizationStatus)
        super.init()
        loc.delegate = self
    }

    @MainActor func requestLocationIfNeeded() {
        if Self.access(loc.authorizationStatus) == .undetermined { loc.requestWhenInUseAuthorization() }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        sink.yield(.locationAccess(Self.access(manager.authorizationStatus)))
    }
    func start() {
        queue.async { [self] in
            client.delegate = self
            for event: CWEventType in [.scanCacheUpdated, .powerDidChange, .ssidDidChange, .linkDidChange] {
                try? client.startMonitoringEvent(with: event)
            }
            emitState()
        }
    }
    func cachedSamples() async -> [ScanSample] {
        await withCheckedContinuation { c in queue.async { [self] in c.resume(returning: readCached(true, true)) } }
    }
    func refreshCache() { queue.async { [self] in sink.yield(.samples(readCached(true, true))) } }
    func setPower(_ on: Bool) {
        queue.async { [self] in
            try? client.interface()?.setPower(on)
            emitState(force: true, settled: true)
        }
    }
    func scan() {
        queue.async { [self] in
            guard !scanning else { return }
            scanning = true
            sink.yield(.scanStarted)
            scanQueue.async { [self] in
                let found = client.interface().flatMap { i in
                    i.powerOn() ? (try? i.scanForNetworks(withSSID: nil)).map(Box.init) : nil
                }
                queue.async { [self] in
                    scanning = false
                    let iface = syncInterface()
                    if let found { sink.yield(.samples(samples(from: found.value, iface: iface))) }
                    sink.yield(.scanFinished(failed: found == nil))
                }
            }
        }
    }
    func join(ssid: String, password: String?, secure: Bool) {
        queue.async { [self] in
            let target = networks[ssid].map { Box(value: $0.network) }
            scanQueue.async { [self] in
                let outcome: JoinOutcome
                if let iface = client.interface(), let net = target?.value {
                    do {
                        try iface.associate(to: net, password: password)
                        outcome = .connected
                    } catch let e as NSError {
                        outcome = JoinPolicy.outcome(
                            forErrorCode: e.code, fallbackMessage: e.localizedDescription,
                            hadPassword: password != nil, secure: secure
                        )
                    }
                } else {
                    outcome = .failed(String(localized: "Network not in range"))
                }
                queue.async { [self] in
                    syncInterface()
                    sink.yield(.joinFinished(ssid: ssid, outcome: outcome))
                }
            }
        }
    }
    func setLive(_ on: Bool) {
        queue.async { [self] in
            live = on
            if on {
                try? client.startMonitoringEvent(with: .linkQualityDidChange)
                let stats = client.interface().flatMap { i in
                    i.powerOn() && i.ssid() != nil ? readStats(i, rssi: i.rssiValue(), tx: i.transmitRate()) : nil
                }
                sink.yield(.stats(stats))
            } else {
                try? client.stopMonitoringEvent(with: .linkQualityDidChange)
            }
        }
    }

    func scanCacheUpdatedForWiFiInterface(withName name: String) {
        queue.async { [self] in sink.yield(live ? .samples(readCached(false, false)) : .cacheUpdated) }
    }
    func powerStateDidChangeForWiFiInterface(withName name: String) { queue.async { [self] in syncInterface() } }
    func ssidDidChangeForWiFiInterface(withName name: String) { queue.async { [self] in emitState() } }
    func linkDidChangeForWiFiInterface(withName name: String) { queue.async { [self] in emitState() } }
    func linkQualityDidChangeForWiFiInterface(withName name: String, rssi: Int, transmitRate: Double) {
        queue.async { [self] in
            guard let iface = client.interface() else {
                if live { sink.yield(.stats(nil)) }
                return
            }
            let same = name == iface.interfaceName
            let info = emitState(iface, rssi: same ? rssi : nil)
            guard live else { return }
            let stats = info.on && info.ssid != nil
                ? readStats(iface, rssi: info.rssi, tx: same ? transmitRate : iface.transmitRate()) : nil
            sink.yield(.stats(stats))
        }
    }

    @discardableResult
    private func syncInterface() -> CWInterface? {
        let iface = client.interface()
        refreshKnown(iface)
        emitState(iface)
        return iface
    }
    private func readCached(_ publish: Bool, _ refresh: Bool) -> [ScanSample] {
        guard let iface = client.interface() else {
            if refresh { knownSSIDsCache = [] }
            return []
        }
        let on = publish ? emitState(iface).on : iface.powerOn()
        if refresh { refreshKnown(iface) }
        return on ? samples(from: iface.cachedScanResults() ?? [], iface: iface) : []
    }
    private func samples(from found: some Collection<CWNetwork>, iface: CWInterface?) -> [ScanSample] {
        let now = Date()
        if knownSSIDsCache == nil { refreshKnown(iface) }
        let known = knownSSIDsCache ?? []
        var out: [ScanSample] = []
        out.reserveCapacity(found.count)
        var best: [String: CWNetwork] = [:]
        for net in found {
            guard let ssid = net.ssid, !ssid.isEmpty else { continue }
            out.append(ScanSample(
                ssid: ssid, bssid: net.bssid ?? "", rssi: net.rssiValue,
                secure: !net.supportsSecurity(.none), known: known.contains(ssid)
            ))
            let beats = best[ssid].map { cur in
                ScanSample.isStronger(
                    rssi: net.rssiValue, bssid: net.bssid ?? "", than: cur.rssiValue, bssid: cur.bssid ?? ""
                )
            } ?? true
            if beats { best[ssid] = net }
        }
        for (ssid, net) in best { networks[ssid] = (net, now) }
        networks = networks.filter { now.timeIntervalSince($0.value.lastSeen) <= PickerSession.pruneInterval }
        return out
    }
    private func refreshKnown(_ iface: CWInterface?) {
        let profiles = iface?.configuration()?.networkProfiles.array ?? []
        knownSSIDsCache = Set(profiles.compactMap { ($0 as? CWNetworkProfile)?.ssid })
    }
    @discardableResult
    private func emitState(
        _ iface: CWInterface? = nil, rssi: Int? = nil, force: Bool = false, settled: Bool = false
    ) -> (on: Bool, ssid: String?, rssi: Int) {
        guard let iface = iface ?? client.interface() else { return (false, nil, 0) }
        let on = iface.powerOn()
        let ssid = on ? iface.ssid() : nil
        let level = on ? (rssi ?? iface.rssiValue()) : 0
        let state = InterfaceState(powerOn: on, ssid: ssid, rssi: level == 0 ? nil : level)
        if force || state != lastInterface {
            lastInterface = state
            sink.yield(settled ? .powerChanged(state) : .interface(state))
        }
        return (on, ssid, level)
    }
    private func readStats(_ iface: CWInterface, rssi: Int, tx: Double) -> LinkStats {
        let ch = iface.wlanChannel()
        let name = iface.interfaceName ?? "en0"
        let ipv4 = storeValue("State:/Network/Interface/\(name)/IPv4")
        let global = ipv4?["Router"] == nil ? storeValue("State:/Network/Global/IPv4") : nil
        let router = (ipv4?["Router"] as? String)
            ?? (global?["PrimaryInterface"] as? String == name ? global?["Router"] as? String : nil)
        return LinkStats(
            rssi: rssi, noise: iface.noiseMeasurement(), channel: ch?.channelNumber,
            band: ch.flatMap { Self.bands[$0.channelBand] }, width: ch.flatMap { Self.widths[$0.channelWidth] },
            standard: Self.standards[iface.activePHYMode()], txRate: tx,
            ipv4: (ipv4?["Addresses"] as? [String])?.first, router: router
        )
    }
    private func storeValue(_ key: String) -> [String: Any]? {
        store.flatMap { SCDynamicStoreCopyValue($0, key as CFString) as? [String: Any] }
    }
    private static func access(_ s: CLAuthorizationStatus) -> LocationAccess {
        s == .notDetermined ? .undetermined : (s == .authorizedAlways || s == .authorized ? .granted : .denied)
    }
    private static let bands: [CWChannelBand: String] = [.band2GHz: "2.4 GHz", .band5GHz: "5 GHz", .band6GHz: "6 GHz"]
    private static let widths: [CWChannelWidth: String] = [
        .width20MHz: "20 MHz", .width40MHz: "40 MHz", .width80MHz: "80 MHz", .width160MHz: "160 MHz",
    ]
    private static let standards: [CWPHYMode: String] = [
        .mode11a: "802.11a", .mode11b: "802.11b", .mode11g: "802.11g", .mode11n: "Wi-Fi 4",
        .mode11ac: "Wi-Fi 5", .mode11ax: "Wi-Fi 6", .mode11be: "Wi-Fi 7",
    ]
}
