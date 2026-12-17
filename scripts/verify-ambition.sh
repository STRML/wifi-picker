#!/bin/bash
# Reproducible /ambition ratchet: release -O benchmarks (A-E), process-level
# locale-override verification (PEN-5b), Swift tests, and source size checks.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

work="$(mktemp -d "${TMPDIR:-/tmp}/wifi-picker-ambition.XXXXXX")"
cleanup() {
    if [ -e "$work" ]; then
        if command -v /usr/bin/trash >/dev/null 2>&1; then
            /usr/bin/trash "$work" >/dev/null 2>&1 || true
        fi
    fi
}
trap cleanup EXIT

echo "=== 1. Release build + binary size ==="
swift build -c release
bin_dir="$(swift build -c release --show-bin-path)"
core_obj="$(find .build -path '*/Products/Release/WifiPickerCore.o' | head -n 1)"
core_mod_dir="$(dirname "$core_obj")"
bin_bytes="$(stat -f%z "$bin_dir/WifiPicker")"
echo "Release binary: $bin_bytes bytes ($bin_dir/WifiPicker)"

echo "=== 2. Compile & run release -O benchmark + PEN-5b locale check ==="
cat > "$work/bench.swift" <<'SWIFT'
import Foundation
import WifiPickerCore

struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func checkLocaleOrder() {
    let words = [
        "Aarhus", "Zebra", "Chata", "Dum", "hotel", "chata", "Czar", "Csaba",
        "alpha", "Alpha", "ALPHA", "Cafe", "cafe", "CAFE", "Resume", "Résumé",
        "net-1", "net-10", "net_2", "net 2", "016airport", "wifi", "WiFi",
    ]
    var session = PickerSession()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    session.ingest(words.map { ScanSample(ssid: $0, bssid: "00:00", rssi: -60) }, at: t0)
    session.open(at: t0)
    let actual = session.slots(in: .other)
    let expected = words.sorted { lhs, rhs in
        switch lhs.localizedCaseInsensitiveCompare(rhs) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
        }
    }
    if actual != expected {
        fputs("LOCALE MISMATCH for \(Locale.current.identifier) (collator=\(Locale.current.collatorIdentifier ?? "nil"))\n", stderr)
        fputs("  actual:   \(actual)\n  expected: \(expected)\n", stderr)
        exit(1)
    }
    print("Locale check PASS: locale=\(Locale.current.identifier) collator=\(Locale.current.collatorIdentifier ?? "nil")")
}

if CommandLine.arguments.contains("--locale-check") {
    checkLocaleOrder()
    exit(0)
}

func measure(_ name: String, ceilingMs: Double, iterations: Int = 5, _ body: () -> Int) -> Bool {
    _ = body()
    var times: [Double] = []
    var sink = 0
    for _ in 0..<iterations {
        let start = ContinuousClock.now
        sink &+= body()
        let elapsed = start.duration(to: .now)
        times.append(Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15)
    }
    times.sort()
    let median = times[times.count / 2]
    let minVal = times.first!
    let pass = median <= ceilingMs
    let status = pass ? "PASS" : "FAIL"
    print(String(
        format: "%-44s median=%8.3f ms  min=%8.3f ms  ceiling=%6.1f ms  [%@] (sink=%d)",
        (name as NSString).utf8String!, median, minVal, ceilingMs, status, sink
    ))
    return pass
}

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
let prefixes = [
    "CorpWiFi", "GuestNet", "Starbucks", "Airport_Free", "Eduroam", "Xfinity",
    "Sam's iPhone", "Maria’s Phone", "Alex's S23", "Galaxy S24", "Pixel 9 Pro",
    "Moto G Power", "Remote Office", "Joe's Pizza", "Café Résumé", "NETGEAR",
    "Verizon MiFi", "OnePlus 12", "Xiaomi 14", "AndroidAP", "Linksys", "TP-Link",
]
let denseSSIDs: [String] = (0..<500).map { "\(prefixes[$0 % prefixes.count])-\($0)" }
let denseSamples: [ScanSample] = (0..<2000).map { i -> ScanSample in
    let ssid = denseSSIDs[i % denseSSIDs.count]
    let bssid = String(format: "aa:bb:cc:%02x:%02x:%02x", (i >> 16) & 0xff, (i >> 8) & 0xff, i & 0xff)
    return ScanSample(ssid: ssid, bssid: bssid, rssi: -90 + (i % 60), secure: (i % 5) != 0, known: (i % 7) == 0)
}
let classifySamples: [ScanSample] = (0..<10_000).map { i -> ScanSample in
    let base = prefixes[i % prefixes.count]
    let ssid = i % 13 == 0 ? "\(base) \(i)" : "\(base)-\(i)"
    return ScanSample(ssid: ssid, bssid: "00:00:00:00:00:01", rssi: -60, secure: true, known: i % 3 == 0)
}
let openBatches: [[ScanSample]] = (0..<1000).map { b in
    var batch: [ScanSample] = []
    batch.reserveCapacity(151)
    for j in 0..<150 {
        let idx = (b * 7 + j) % 200
        batch.append(ScanSample(
            ssid: denseSSIDs[idx], bssid: "aa:bb:cc:00:\(j / 10):\(j % 10)",
            rssi: -85 + ((b + j) % 45), secure: true, known: idx % 5 == 0
        ))
    }
    if b % 10 == 0 {
        batch.append(ScanSample(ssid: "Arrival-\(b)", bssid: "ff:00:00:00:00:01", rssi: -55, secure: true, known: false))
    }
    return batch
}

var ok = true
ok = measure("A. Freeze 10,000 SSIDs (classify+sort)", ceilingMs: 15.0) {
    var s = PickerSession()
    s.ingest(classifySamples, at: t0)
    s.open(at: t0)
    return s.readingOrder.count
} && ok

ok = measure("B. Dense Open (2k BSSIDs -> 500 SSIDs) x20", ceilingMs: 12.0) {
    var total = 0
    for _ in 0..<20 {
        var s = PickerSession()
        s.ingest(denseSamples, at: t0)
        s.open(at: t0)
        total += s.tallestColumnCount
    }
    return total
} && ok

ok = measure("C. Live Open Storm (1000x 150-BSSID batches)", ceilingMs: 25.0) {
    var s = PickerSession()
    s.ingest(Array(denseSamples.prefix(600)), at: t0)
    s.open(at: t0)
    var now = t0
    for batch in openBatches {
        now = now.addingTimeInterval(1)
        s.ingest(batch, at: now)
    }
    return s.readingOrder.count
} && ok

ok = measure("D. Nav+Lookup 50k ops on 500-SSID grid", ceilingMs: 5.0) {
    var s = PickerSession()
    s.ingest(denseSamples, at: t0)
    s.open(at: t0)
    var focus: String? = nil
    var hits = 0
    let dirs: [MoveDirection] = [.down, .right, .down, .left, .up, .right]
    for i in 0..<50_000 {
        focus = s.move(from: focus, dirs[i % dirs.count])
        if let f = focus {
            if s.column(of: f) != nil { hits += 1 }
            if s.cell(for: f, at: t0)?.dimmed == false { hits += 1 }
        }
    }
    return hits
} && ok

ok = measure("E. Property Workload (500 freeze/absorb eps)", ceilingMs: 45.0) {
    var total = 0
    let pool = (0..<60).map { $0 % 6 == 0 ? "Galaxy-\($0)" : "net-\($0)" }
    for iteration in 0..<500 {
        var r = SplitMix64(seed: UInt64(iteration) &+ 1)
        var s = PickerSession()
        var now = t0
        func randBatch() -> [ScanSample] {
            let count = Int.random(in: 1...25, using: &r)
            return (0..<count).flatMap { _ -> [ScanSample] in
                let ssid = pool.randomElement(using: &r)!
                let bssids = Int.random(in: 1...3, using: &r)
                return (0..<bssids).map { idx in
                    ScanSample(
                        ssid: ssid, bssid: "\(ssid)-\(idx)",
                        rssi: Int.random(in: -95 ... -30, using: &r),
                        secure: Bool.random(using: &r), known: Bool.random(using: &r)
                    )
                }
            }
        }
        s.ingest(randBatch(), at: now)
        s.open(at: now)
        for _ in 0..<15 {
            now = now.addingTimeInterval(Double.random(in: 0...90, using: &r))
            s.ingest(randBatch(), at: now)
        }
        total += s.readingOrder.count
    }
    return total
} && ok

if !ok { exit(1) }
SWIFT

swiftc -O -swift-version 6 -I "$core_mod_dir" "$core_obj" "$work/bench.swift" -o "$work/bench"
"$work/bench"

echo "=== 3. Process-level locale override verification (PEN-5b) ==="
"$work/bench" --locale-check -AppleLocale en_US
"$work/bench" --locale-check -AppleLocale en_US -AppleLanguages '(cs-CZ,en-US)'
"$work/bench" --locale-check -AppleLocale en_US -AppleCollationOrder cs
"$work/bench" --locale-check -AppleLocale en_US -AppleCollationOrder da

echo "=== 4. Unit, property, and differential oracle tests ==="
swift test

echo "=== 5. Source size & anti-line-packing checks ==="
swift_files=(Sources/WifiPickerCore/*.swift Sources/WifiPicker/*.swift Sources/WifiPicker/Views/*.swift)
loc="$(wc -l "${swift_files[@]}" | tail -n 1 | awk '{print $1}')"
bytes="$(wc -c "${swift_files[@]}" | tail -n 1 | awk '{print $1}')"
gt120="$(awk 'length > 120 { c++ } END { print c + 0 }' "${swift_files[@]}")"
echo "Sources/ files=${#swift_files[@]}  LOC=$loc (baseline 2680)  bytes=$bytes (baseline 90466)  gt120=$gt120 (baseline 3)"
if [ "$gt120" -gt 3 ]; then
    echo "FAIL: $gt120 lines exceed 120 columns (max 3)" >&2
    exit 1
fi
if [ "$loc" -gt 1800 ]; then
    echo "FAIL: LOC $loc exceeds ratchet ceiling 1800" >&2
    exit 1
fi
echo "ALL RATCHETS PASSED"
