import Foundation

public struct ScanSample: Sendable, Equatable {
    public var ssid, bssid: String
    public var rssi: Int
    public var secure, known: Bool
    public init(ssid: String, bssid: String, rssi: Int, secure: Bool = true, known: Bool = false) {
        self.ssid = ssid
        self.bssid = bssid
        self.rssi = rssi
        self.secure = secure
        self.known = known
    }
    public static func isStronger(rssi: Int, bssid: String, than otherRSSI: Int, bssid otherBSSID: String) -> Bool {
        rssi != otherRSSI ? rssi > otherRSSI : bssid < otherBSSID
    }
}

public struct NetworkEntry: Sendable, Equatable {
    public var ssid: String
    public var rssi: Int
    public var secure, known: Bool
    public var firstSeen, lastSeen: Date
    public var signal: Double { SignalLevel.value(forRSSI: rssi) }
}

public enum SignalLevel {
    public static func value(forRSSI rssi: Int) -> Double { min(1, max(0, (Double(rssi) + 90) / 45)) }
}

public enum ColumnKind: Int, Sendable, CaseIterable {
    case hotspots, known, other
    static func classify(_ e: NetworkEntry) -> ColumnKind {
        HotspotClassifier.isHotspot(e.ssid) ? .hotspots : (e.known ? .known : .other)
    }
}

public struct LayoutColumn: Sendable, Equatable {
    public let kind: ColumnKind
    public var slots: [String]
    public init(kind: ColumnKind, slots: [String]) {
        self.kind = kind
        self.slots = slots
    }
}

public struct LayoutCell: Sendable, Equatable {
    public let entry: NetworkEntry
    public let dimmed: Bool
}

public enum MoveDirection: Sendable, Equatable { case left, right, up, down }
public enum PanelKey: Sendable, Equatable { case escape, confirm, arrow(MoveDirection) }
public enum LocationAccess: Sendable, Equatable { case undetermined, granted, denied }

public struct InterfaceState: Sendable, Equatable {
    public var powerOn: Bool
    public var ssid: String?
    public var rssi: Int?
    public init(powerOn: Bool, ssid: String?, rssi: Int?) {
        self.powerOn = powerOn
        self.ssid = ssid
        self.rssi = rssi
    }
}

public struct LinkStats: Sendable, Equatable {
    public var rssi, noise: Int
    public var channel: Int?
    public var band, width, standard, ipv4, router: String?
    public var txRate: Double
    public var snr: Int { rssi - noise }
    public init(
        rssi: Int, noise: Int, channel: Int?, band: String?, width: String?,
        standard: String?, txRate: Double, ipv4: String?, router: String?
    ) {
        self.rssi = rssi
        self.noise = noise
        self.channel = channel
        self.band = band
        self.width = width
        self.standard = standard
        self.txRate = txRate
        self.ipv4 = ipv4
        self.router = router
    }
}
