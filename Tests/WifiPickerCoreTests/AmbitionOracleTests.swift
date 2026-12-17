import Foundation
import Observation
import Testing
@testable import WifiPickerCore

@Suite struct AmbitionOracleTests {
    // MARK: - ScanSample tie-break & across-batch overwrite / multi-BSSID dedup

    @Test func scanSampleIsStrongerTieBreaksByRSSIThenLexicographicBSSID() {
        #expect(ScanSample.isStronger(rssi: -45, bssid: "ff:ff", than: -55, bssid: "00:00"))
        #expect(!ScanSample.isStronger(rssi: -65, bssid: "00:00", than: -55, bssid: "ff:ff"))
        #expect(ScanSample.isStronger(rssi: -55, bssid: "aa:01", than: -55, bssid: "bb:02"))
        #expect(!ScanSample.isStronger(rssi: -55, bssid: "bb:02", than: -55, bssid: "aa:01"))
        #expect(!ScanSample.isStronger(rssi: -55, bssid: "aa:01", than: -55, bssid: "aa:01"))
    }

    @Test func ingestOverwritesKnownAndSecureAcrossBatchesAndPreservesFirstSeen() throws {
        var session = openedSession([
            sample("corp", rssi: -45, bssid: "aa:01", secure: true, known: true),
        ])
        let first = try #require(session.cell(for: "corp", at: t0))
        #expect(first.entry.known)
        #expect(first.entry.secure)

        let t1 = t0.addingTimeInterval(10)
        session.ingest([sample("corp", rssi: -70, bssid: "aa:02", secure: false, known: false)], at: t1)
        let second = try #require(session.cell(for: "corp", at: t1))
        #expect(second.entry.known == false)
        #expect(second.entry.secure == false)
        #expect(second.entry.rssi == -70)
        #expect(second.entry.firstSeen == t0)
        #expect(second.entry.lastSeen == t1)
        #expect(session.slots(in: .known) == ["corp"])

        session.close()
        let reopened = session.open(at: t0.addingTimeInterval(15))
        #expect(reopened)
        #expect(session.slots(in: .known).isEmpty)
        #expect(session.slots(in: .other) == ["corp"])
    }

    @Test func liveMultiBSSIDArrivalDeduplicatesAndUsesMergedKnownForClassification() throws {
        var session = openedSession([sample("anchor", known: false)])
        let t1 = t0.addingTimeInterval(5)
        session.ingest([
            sample("office", rssi: -72, bssid: "aa:01", secure: false, known: false),
            sample("office", rssi: -52, bssid: "aa:02", secure: true, known: true),
            sample("office", rssi: -60, bssid: "aa:03", secure: false, known: false),
        ], at: t1)

        #expect(session.slots(in: .known) == ["office"])
        #expect(session.slots(in: .other) == ["anchor"])
        #expect(session.readingOrder.filter { $0 == "office" }.count == 1)
        #expect(session.column(of: "office") == .known)
        let cell = try #require(session.cell(for: "office", at: t1))
        #expect(cell.entry.known)
        #expect(cell.entry.secure)
        #expect(cell.entry.rssi == -52)
    }

    // MARK: - HotspotClassifier differential oracle

    private static func referenceIsHotspot(_ ssid: String) -> Bool {
        let keywords = [
            "iphone", "ipad", "galaxy", "pixel", "androidap", "android", "oneplus", "redmi", "xiaomi",
            "hotspot", "mifi", "jetpack",
        ]
        return keywords.contains { ssid.range(of: $0, options: .caseInsensitive) != nil }
            || ssid.contains(/(?i)(^|[^\p{L}])moto/)
            || ssid.contains(/(?i)^[^'’]+['’]s\s+(phone|mobile|tablet|note|s\d+|z\s?(flip|fold))/)
    }

    @Test func hotspotClassifierMatchesReferenceAcrossAdversarialAndGeneratedCorpus() {
        let adversarial = [
            "iphone\u{0301}", "iPhone\u{FE0F}", "iPhone\u{200D}", "jetpac\u{212A}", "hot\u{017F}pot",
            "mi\u{FB01}", "moto\u{0301}", "x\u{0301}moto", "e\u{200D}moto", "a’moto", "’moto",
            "Sam's phone\u{0301}", "Sam's S\u{00B2}", "Sam's S\u{2460}", "a's z\r\nflip",
            "a's s\u{0661}", "a's s\u{FF11}", "a's\u{0301} phone",
            "a’’s phone", "a's z\r\n\r\nflip", "a's z\n\rflip", "a's zflip", "a's z\tfold",
            "a's\t\r\n phone", "'s phone", "’s phone", "Sam's a's phone", "a's s0", "a's S",
            "Café Résumé-42", "Café's Phone", "Café moto", "a\u{0301}moto", "1moto", "amotov",
            "m\u{0301}oto", "hot\u{017F}pot-5G", "MI\u{FB01}", "JETPAC\u{212A}", "a’\u{0301}s phone",
            "", "a", "abc", "moto", "MOTO", "Sam's Z Fold 5", "Sam’s Z\u{0B}Flip", "Sam's Z\u{0C}Fold",
        ]
        for s in adversarial {
            #expect(
                HotspotClassifier.isHotspot(s) == Self.referenceIsHotspot(s),
                "adversarial mismatch for \(s.debugDescription)"
            )
        }

        var rng = SplitMix64(seed: 0xC0DE_100)
        let prefixes = ["", "Sam", "Alex", "Corp", "Guest", "a", "123", "My-", "X_", "’", "'"]
        let quotes = ["'", "’", "'", "’", ""]
        let spaces = [" ", "  ", "\t", "\r\n", "\n", "\u{0B}", "\u{0C}", ""]
        let stems = [
            "phone", "Phone", "mobile", "tablet", "note", "Note9", "s23", "S0", "s", "sX",
            "zflip", "z flip", "z fold", "z\r\nflip", "z\r\nfold", "z  flip", "z\n\rflip", "z",
            "iphone", "iPad", "GALAXY", "PiXeL", "Android", "AndroidAP", "OnePlus", "Redmi",
            "Xiaomi", "HotSpot", "MiFi", "JetPack", "moto", "Moto", "amotov", "1moto", "’moto",
            "pizza", "cafe", "wifi", "router", "net", "home",
        ]
        let suffixes = ["", " 5G", "-2", "_pro", "!", "’"]
        for _ in 0..<1500 {
            let p = prefixes[Int(rng.next() % UInt64(prefixes.count))]
            let q = quotes[Int(rng.next() % UInt64(quotes.count))]
            let sBit = (rng.next() & 1) == 0 ? "s" : "S"
            let sp = spaces[Int(rng.next() % UInt64(spaces.count))]
            let st = stems[Int(rng.next() % UInt64(stems.count))]
            let sf = suffixes[Int(rng.next() % UInt64(suffixes.count))]
            let candidate = q.isEmpty ? "\(p)\(sp)\(st)\(sf)" : "\(p)\(q)\(sBit)\(sp)\(st)\(sf)"
            #expect(
                HotspotClassifier.isHotspot(candidate) == Self.referenceIsHotspot(candidate),
                "generated mismatch for \(candidate.debugDescription)"
            )
        }
    }

    // MARK: - ssidPrecedes differential oracle & strict weak ordering across 15 locales

    private static func referencePrecedes(_ lhs: String, _ rhs: String, locale: Locale) -> Bool {
        switch lhs.compare(rhs, options: .caseInsensitive, locale: locale) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
        }
    }

    @Test func ssidPrecedesMatchesReferenceAndStrictWeakOrderingAcross15Locales() {
        let fastLocales: Set<String> = ["en_US", "de_DE", "fr_FR", "es_ES", "ja_JP"]
        let allLocales = [
            "en_US", "en_US_POSIX", "de_DE", "fr_FR", "es_ES", "es_ES@collation=traditional",
            "ja_JP", "cs_CZ", "sk_SK", "da_DK", "nb_NO", "hu_HU", "hr_HR", "cy_GB", "sq_AL",
        ]
        let corpus = [
            "", "0", "9", "A", "a", "a1", "a10", "a2", "a-", "a-1", "a-2", "a_", "a ",
            "Ab", "aB", "aa", "ab", "b", "CAFE", "Cafe", "cafe", "Café-1", "Café-2", "Café-10",
            "Cafe\u{0301}", "Ca\u{0301}", "Co", "A\u{0301}", "a\u{0301}",
            "ch", "ci", "cs", "cz", "d", "dd", "dh", "dz", "gy", "gz",
            "lj", "ll", "ly", "lz", "nj", "nz", "Resume", "Résumé", "sy", "sz", "☕️", "🙂 cafe",
        ]

        for id in allLocales {
            let loc = Locale(identifier: id)
            let isFast = PickerSession.isStandardASCIICollation(loc)
            #expect(isFast == fastLocales.contains(id), "collator gate mismatch for \(id)")

            let expected = corpus.sorted { Self.referencePrecedes($0, $1, locale: loc) }
            let actual = corpus.sorted { PickerSession.ssidPrecedes($0, $1, asciiFast: isFast, locale: loc) }
            #expect(actual == expected, "sorted order mismatch for \(id)")

            for i in 0..<expected.count {
                let a = expected[i]
                #expect(!PickerSession.ssidPrecedes(a, a, asciiFast: isFast, locale: loc), "irreflexivity \(id)")
                for j in (i + 1)..<expected.count {
                    let b = expected[j]
                    let ltAB = PickerSession.ssidPrecedes(a, b, asciiFast: isFast, locale: loc)
                    let ltBA = PickerSession.ssidPrecedes(b, a, asciiFast: isFast, locale: loc)
                    #expect(ltAB == Self.referencePrecedes(a, b, locale: loc), "pair mismatch \(id): \(a) vs \(b)")
                    #expect(ltBA == Self.referencePrecedes(b, a, locale: loc), "rev mismatch \(id): \(b) vs \(a)")
                    #expect(!(ltAB && ltBA), "asymmetry \(id): \(a) vs \(b)")
                    if !id.contains("POSIX") {
                        #expect(ltAB && !ltBA, "transitivity \(id): \(a) < \(b)")
                    }
                }
            }
        }
    }

    // MARK: - Observation & layoutGrew event ratchets

    @MainActor
    private final class MainActorCounter {
        var value = 0
    }

    @MainActor
    @Test func dimmingClockSuppressesSpuriousInvalidationsAndFiresOnCrossingForwardAndBackward() async throws {
        let clock = TestClock()
        let env = FakeEnvironment(cachedSamples: [sample("Steady", secure: false)])
        let model = PickerModel(environment: env, clock: clock.makeClock())
        #expect(await model.open().value)

        let invalidations = MainActorCounter()
        func observeSteady() {
            withObservationTracking {
                _ = model.cell(for: "Steady")
            } onChange: {
                MainActor.assumeIsolated { invalidations.value += 1 }
            }
        }

        // Ticks before 60s must trigger 0 invalidations.
        observeSteady()
        for _ in 0..<11 {
            await clock.advanceThroughNextTick(by: 5)
        }
        #expect(invalidations.value == 0)
        #expect(try #require(model.cell(for: "Steady")).dimmed == false)

        // Crossing 60s dims and triggers invalidation.
        await clock.advanceThroughNextTick(by: 5)
        #expect(invalidations.value == 1)
        #expect(try #require(model.cell(for: "Steady")).dimmed)

        // Backward clock jump undims and triggers invalidation.
        observeSteady()
        await clock.advanceThroughNextTick(by: -30)
        #expect(invalidations.value == 2)
        #expect(try #require(model.cell(for: "Steady")).dimmed == false)
        model.close()
    }

    @MainActor
    @Test func openEmptyLiveArrivalCrossingDimThresholdInvalidatesAndDims() async throws {
        let clock = TestClock()
        let env = FakeEnvironment(cachedSamples: [])
        let model = PickerModel(environment: env, clock: clock.makeClock())
        #expect(await model.open().value)

        clock.set(t0.addingTimeInterval(10))
        env.send(.samples([sample("Late", secure: false)]))
        await drainMainActor()
        #expect(try #require(model.cell(for: "Late")).dimmed == false)

        let invalidations = MainActorCounter()
        withObservationTracking {
            _ = model.cell(for: "Late")
        } onChange: {
            MainActor.assumeIsolated { invalidations.value += 1 }
        }

        await clock.advanceThroughNextTick(by: 55)
        #expect(invalidations.value == 0)

        await clock.advanceThroughNextTick(by: 5)
        #expect(invalidations.value == 1)
        #expect(try #require(model.cell(for: "Late")).dimmed)
        model.close()
    }

    @MainActor
    @Test func layoutGrewEmitsOnlyWhenTallestColumnCountIncreases() async {
        let env = FakeEnvironment(cachedSamples: [
            sample("other-1"), sample("other-2"),
            sample("known-1", known: true),
        ])
        let model = PickerModel(environment: env, clock: TestClock().makeClock())
        var events: [PanelLifecycleEvent] = []
        model.onPanelEvent = { events.append($0) }
        #expect(await model.open().value)
        #expect(events == [.opened])
        #expect(model.tallestColumnCount == 2)

        // RSSI-only update: 0 .layoutGrew.
        env.send(.samples([sample("other-1", rssi: -40)]))
        await drainMainActor()
        #expect(events == [.opened])

        // Arrival in shorter column (.known grows 1 -> 2, tallest stays 2): 0 .layoutGrew.
        env.send(.samples([sample("known-2", known: true)]))
        await drainMainActor()
        #expect(model.tallestColumnCount == 2)
        #expect(events == [.opened])

        // Arrival that increases tallestColumnCount (2 -> 3): emits .layoutGrew.
        env.send(.samples([sample("other-3")]))
        await drainMainActor()
        #expect(model.tallestColumnCount == 3)
        #expect(events == [.opened, .layoutGrew])
        model.close()
    }

    @Test func joinPolicyMapsAllCoreWLANErrorCodesVerbatim() {
        let expected: [(Int, String)] = [
            (1, "Enterprise authentication failed"), (-3900, "Invalid Wi-Fi request"),
            (-3901, "Out of memory"), (-3902, "Couldn’t join network"),
            (-3903, "Network not supported"), (-3904, "Invalid network response"),
            (-3905, "Connection timed out"), (-3906, "Association failed"),
            (-3907, "Unsupported network capabilities"), (-3908, "Reassociation denied"),
            (-3909, "Network denied connection"), (-3910, "Unsupported authentication"),
            (-3911, "Authentication failed"), (-3912, "Authentication challenge failed"),
            (-3913, "Access point is full"), (-3914, "Incompatible Wi-Fi rates"),
            (-3915, "Incompatible Wi-Fi settings"), (-3916, "Incompatible Wi-Fi settings"),
            (-3917, "Invalid network response"), (-3918, "Unsupported encryption"),
            (-3919, "Unsupported encryption"), (-3920, "Unsupported security mode"),
            (-3921, "Unsupported WPA version"), (-3922, "Invalid security settings"),
            (-3923, "Security cipher rejected"), (-3924, "Invalid network key"),
            (-3925, "WPA handshake timed out"), (-3926, "Incompatible Wi-Fi mode"),
            (-3927, "Incompatible Wi-Fi mode"), (-3928, "Wi-Fi interface unavailable"),
            (-3929, "Wi-Fi service busy"), (-3930, "Operation not permitted"),
            (-3931, "Couldn’t join network"),
        ]
        for (code, message) in expected {
            #expect(
                JoinPolicy.localizedErrorMessage(forErrorCode: code, fallback: "Custom") == message,
                "code \(code)"
            )
        }
    }
}
