import Foundation

enum HotspotClassifier {
    private static let keywords: [(String, UInt32)] = [
        "iphone", "ipad", "galaxy", "pixel", "android", "oneplus",
        "redmi", "xiaomi", "hotspot", "mifi", "jetpack",
    ].map { ($0, reqMask($0)) }
    private static let motoMask = reqMask("moto")

    static func isHotspot(_ ssid: String) -> Bool {
        var copy = ssid
        if let fast = copy.withUTF8(fastIsHotspot) { return fast }
        var mask: UInt32 = 0
        for b in ssid.utf8 where (b | 0x20) >= 0x61 && (b | 0x20) <= 0x7A { mask |= 1 << ((b | 0x20) - 0x61) }
        for (kw, req) in keywords where (mask & req) == req {
            if ssid.range(of: kw, options: .caseInsensitive) != nil { return true }
        }
        if (mask & motoMask) == motoMask, ssid.contains(/(?i)(^|[^\p{L}])moto/) { return true }
        return (ssid.utf8.contains(0x27) || ssid.contains("’"))
            && ssid.contains(/(?i)^[^'’]+['’]s\s+(phone|mobile|tablet|note|s\d+|z\s?(flip|fold))/)
    }

    private static func fastIsHotspot(_ buf: UnsafeBufferPointer<UInt8>) -> Bool? {
        let n = buf.count
        var i = 0
        var q = -1
        while i < n {
            let b = buf[i]
            if b < 0x80 {
                if q == -1, b == 0x27 { q = i > 0 ? i + 1 : -2 }
                i += 1
            } else if b == 0xE2, i + 2 < n, buf[i + 1] == 0x80, buf[i + 2] == 0x99, i + 3 == n || buf[i + 3] < 0x80 {
                if q == -1 { q = i > 0 ? i + 3 : -2 }
                i += 3
            } else { return nil }
        }
        var p = 0
        while p + 4 <= n {
            switch buf[p] | 0x20 {
            case 0x61: if eq(buf, p, "android") { return true }
            case 0x67: if eq(buf, p, "galaxy") { return true }
            case 0x68: if eq(buf, p, "hotspot") { return true }
            case 0x69: if eq(buf, p, "ipad") || eq(buf, p, "iphone") { return true }
            case 0x6A: if eq(buf, p, "jetpack") { return true }
            case 0x6D:
                if eq(buf, p, "mifi") { return true }
                if eq(buf, p, "moto"), p == 0 || !isLetter(buf[p - 1]) { return true }
            case 0x6F: if eq(buf, p, "oneplus") { return true }
            case 0x70: if eq(buf, p, "pixel") { return true }
            case 0x72: if eq(buf, p, "redmi") { return true }
            case 0x78: if eq(buf, p, "xiaomi") { return true }
            default: break
            }
            p += 1
        }
        guard q > 0, q + 3 < n, (buf[q] | 0x20) == 0x73 else { return false }
        var j = q + 1
        while j < n, isWS(buf[j]) { j += 1 }
        guard j > q + 1, j < n else { return false }
        if eq(buf, j, "phone") || eq(buf, j, "mobile") || eq(buf, j, "tablet") || eq(buf, j, "note") { return true }
        let c = buf[j] | 0x20
        if c == 0x73 { return j + 1 < n && buf[j + 1] >= 0x30 && buf[j + 1] <= 0x39 }
        guard c == 0x7A else { return false }
        var k = j + 1
        if k < n {
            if buf[k] == 0x0D, k + 1 < n, buf[k + 1] == 0x0A { k += 2 }
            else if isWS(buf[k]) { k += 1 }
        }
        return eq(buf, k, "flip") || eq(buf, k, "fold")
    }

    private static func reqMask(_ w: String) -> UInt32 {
        w.utf8.reduce(0) { acc, b in b == 0x66 || b == 0x6B || b == 0x73 ? acc : acc | (1 << (b - 0x61)) }
    }

    @inline(__always)
    private static func eq(_ buf: UnsafeBufferPointer<UInt8>, _ pos: Int, _ lit: StaticString) -> Bool {
        let len = lit.utf8CodeUnitCount
        guard pos + len <= buf.count else { return false }
        var k = 0
        while k < len {
            if (buf[pos + k] | 0x20) != lit.utf8Start[k] { return false }
            k += 1
        }
        return true
    }

    @inline(__always) private static func isLetter(_ b: UInt8) -> Bool { (b | 0x20) >= 0x61 && (b | 0x20) <= 0x7A }
    @inline(__always) private static func isWS(_ b: UInt8) -> Bool { (b >= 0x09 && b <= 0x0D) || b == 0x20 }
}

public struct PickerSession: Sendable {
    public static let pruneInterval: TimeInterval = 300
    public static let dimInterval: TimeInterval = 60

    private struct EntrySlot: Sendable {
        var entry: NetworkEntry
        var bestBSSID: String
        var batchGen: UInt64
        var pos: UInt32 = .max
    }

    private var entries: [String: EntrySlot] = [:]
    private var batchGen: UInt64 = 0
    public private(set) var columns: [LayoutColumn]
    public private(set) var isOpen = false
    public private(set) var tallestColumnCount = 0

    public init() { columns = ColumnKind.allCases.map { LayoutColumn(kind: $0, slots: []) } }
    public func slots(in kind: ColumnKind) -> [String] { columns[kind.rawValue].slots }
    public mutating func close() { isOpen = false }

    public var readingOrder: [String] {
        var out: [String] = []
        out.reserveCapacity(columns[0].slots.count + columns[1].slots.count + columns[2].slots.count)
        for col in columns { out.append(contentsOf: col.slots) }
        return out
    }

    public func column(of ssid: String) -> ColumnKind? {
        guard let pos = entries[ssid]?.pos, pos != .max else { return nil }
        return ColumnKind(rawValue: Int(pos >> 28))
    }

    public func cell(for ssid: String, at now: Date) -> LayoutCell? {
        guard let e = entries[ssid]?.entry else { return nil }
        return LayoutCell(entry: e, dimmed: now.timeIntervalSince(e.lastSeen) >= Self.dimInterval)
    }

    public mutating func ingest(_ samples: [ScanSample], at now: Date) {
        batchGen &+= 1
        let gen = batchGen
        if entries.isEmpty, samples.count >= 64 { entries.reserveCapacity(samples.count / 2) }
        var arrivals: [String] = []
        for s in samples where !s.ssid.isEmpty {
            if let idx = entries.index(forKey: s.ssid) {
                Self.merge(&entries.values[idx], s, at: now, gen: gen)
            } else {
                let entry = NetworkEntry(
                    ssid: s.ssid, rssi: s.rssi, secure: s.secure, known: s.known, firstSeen: now, lastSeen: now
                )
                entries[s.ssid] = EntrySlot(entry: entry, bestBSSID: s.bssid, batchGen: gen)
                if isOpen { arrivals.append(s.ssid) }
            }
        }
        guard isOpen, !arrivals.isEmpty else { return }
        if arrivals.count > 1 {
            let fast = Self.isStandardASCIICollation()
            arrivals.sort { Self.ssidPrecedes($0, $1, asciiFast: fast, locale: nil) }
        }
        for ssid in arrivals {
            guard let idx = entries.index(forKey: ssid) else { continue }
            let col = ColumnKind.classify(entries.values[idx].entry).rawValue
            let row = columns[col].slots.count
            columns[col].slots.append(ssid)
            entries.values[idx].pos = (UInt32(col) << 28) | UInt32(row)
            if row + 1 > tallestColumnCount { tallestColumnCount = row + 1 }
        }
    }

    @discardableResult
    public mutating func open(at now: Date) -> Bool {
        guard !isOpen else { return false }
        if entries.values.contains(where: { now.timeIntervalSince($0.entry.lastSeen) > Self.pruneInterval }) {
            entries = entries.filter { now.timeIntervalSince($0.value.entry.lastSeen) <= Self.pruneInterval }
        }
        freeze()
        isOpen = true
        return true
    }

    public func move(from ssid: String?, _ direction: MoveDirection) -> String? {
        guard let ssid, let pos = entries[ssid]?.pos, pos != .max else {
            return columns.first(where: { !$0.slots.isEmpty })?.slots[0]
        }
        let col = Int(pos >> 28)
        let row = Int(pos & 0x0FFF_FFFF)
        if direction == .up { return columns[col].slots[max(0, row - 1)] }
        if direction == .down { return columns[col].slots[min(columns[col].slots.count - 1, row + 1)] }
        let step = direction == .left ? -1 : 1
        var c = col + step
        while columns.indices.contains(c) {
            if !columns[c].slots.isEmpty { return columns[c].slots[min(row, columns[c].slots.count - 1)] }
            c += step
        }
        return ssid
    }

    func dimmingChanged(from oldNow: Date, to newNow: Date) -> Bool {
        entries.values.contains {
            let t = $0.entry.lastSeen
            return (oldNow.timeIntervalSince(t) >= Self.dimInterval)
                != (newNow.timeIntervalSince(t) >= Self.dimInterval)
        }
    }

    private static func merge(_ slot: inout EntrySlot, _ s: ScanSample, at now: Date, gen: UInt64) {
        if slot.batchGen != gen {
            (slot.entry.rssi, slot.entry.secure, slot.entry.known) = (s.rssi, s.secure, s.known)
            (slot.entry.lastSeen, slot.bestBSSID, slot.batchGen) = (now, s.bssid, gen)
        } else {
            if s.known { slot.entry.known = true }
            if ScanSample.isStronger(rssi: s.rssi, bssid: s.bssid, than: slot.entry.rssi, bssid: slot.bestBSSID) {
                (slot.entry.rssi, slot.entry.secure, slot.bestBSSID) = (s.rssi, s.secure, s.bssid)
            }
        }
    }

    private mutating func freeze() {
        for i in columns.indices { columns[i].slots.removeAll(keepingCapacity: true) }
        for slot in entries.values { columns[ColumnKind.classify(slot.entry).rawValue].slots.append(slot.entry.ssid) }
        let fast = Self.isStandardASCIICollation()
        var tallest = 0
        for col in columns.indices {
            columns[col].slots.sort { Self.ssidPrecedes($0, $1, asciiFast: fast, locale: nil) }
            let slots = columns[col].slots
            if slots.count > tallest { tallest = slots.count }
            let tag = UInt32(col) << 28
            for row in slots.indices {
                if let idx = entries.index(forKey: slots[row]) { entries.values[idx].pos = tag | UInt32(row) }
            }
        }
        tallestColumnCount = tallest
    }

    static func isStandardASCIICollation(_ locale: Locale = .current) -> Bool {
        let collator = Locale(identifier: locale.collatorIdentifier ?? locale.identifier)
        guard locale.collation == .standard, collator.collation == .standard,
              !locale.identifier.localizedCaseInsensitiveContains("posix"),
              !collator.identifier.localizedCaseInsensitiveContains("posix"),
              let lang = collator.language.languageCode?.identifier else { return false }
        return lang == "en" || lang == "de" || lang == "fr" || lang == "es" || lang == "ja"
    }

    static func ssidPrecedes(_ lhs: String, _ rhs: String, locale: Locale? = nil) -> Bool {
        ssidPrecedes(lhs, rhs, asciiFast: isStandardASCIICollation(locale ?? .current), locale: locale)
    }

    static func ssidPrecedes(_ lhs: String, _ rhs: String, asciiFast: Bool, locale: Locale?) -> Bool {
        if asciiFast {
            var a = lhs
            var b = rhs
            if let fast = a.withUTF8({ ab in b.withUTF8 { bb in asciiFastPrecedes(ab, bb) } }) { return fast }
        }
        let order = locale.map { lhs.compare(rhs, options: .caseInsensitive, locale: $0) }
            ?? lhs.localizedCaseInsensitiveCompare(rhs)
        return order == .orderedAscending || (order == .orderedSame && lhs.utf8.lexicographicallyPrecedes(rhs.utf8))
    }

    private static func asciiFastPrecedes(_ a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>) -> Bool? {
        let count = min(a.count, b.count)
        var firstRawLess: Bool?
        var i = 0
        while i < count {
            let (ba, bb) = (a[i], b[i])
            if ba != bb {
                if ba >= 0x80 || bb >= 0x80 { return nil }
                let (la, lb) = (lower(ba), lower(bb))
                if la != lb {
                    guard isAlnum(la), isAlnum(lb),
                          i + 1 == a.count || a[i + 1] < 0x80,
                          i + 1 == b.count || b[i + 1] < 0x80 else { return nil }
                    return la < lb
                }
                if firstRawLess == nil { firstRawLess = ba < bb }
            }
            i += 1
        }
        if a.count == b.count { return firstRawLess ?? false }
        let longer = a.count > b.count ? a : b
        let next = lower(longer[count])
        guard isAlnum(next), count + 1 == longer.count || longer[count + 1] < 0x80 else { return nil }
        return a.count < b.count
    }

    @inline(__always) private static func lower(_ b: UInt8) -> UInt8 { b >= 0x41 && b <= 0x5A ? b | 0x20 : b }
    @inline(__always)
    private static func isAlnum(_ b: UInt8) -> Bool { (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7A) }
}
