struct LaunchOptions: Equatable {
    var openPanel = false
    var demo = false
    var recordTourPath: String?
    var dumpFramesPath: String?

    init(arguments: [String]) {
        openPanel = arguments.contains("--open-panel")
        recordTourPath = Self.value(of: "--record-tour", in: arguments)
        demo = recordTourPath != nil || arguments.contains("--demo")
        dumpFramesPath = Self.value(of: "--dump-frames", in: arguments)
    }

    private static func value(of flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag) else { return nil }
        let next = arguments.index(after: index)
        return arguments.indices.contains(next) ? arguments[next] : nil
    }
}
