import AppKit
import WifiPickerCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: StatusItemController?
    private var model: PickerModel?
    private var dumper: FrameDumper?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let options = LaunchOptions(arguments: CommandLine.arguments)
        let environment: any PickerEnvironment = options.demo
            ? DemoEnvironment(latency: options.recordTourPath == nil ? .zero : DemoTour.latency)
            : MacWiFiEnvironment()
        let model = PickerModel(environment: environment)
        let dumper = options.dumpFramesPath.map { path -> FrameDumper in
            let dumper = FrameDumper(path: path)
            model.onScanFinished = { dumper.scanFinished() }
            return dumper
        }
        let demoHover = options.recordTourPath == nil ? nil : DemoHover()
        let controller = StatusItemController(model: model, frameDumper: dumper, demoHover: demoHover)
        self.model = model
        self.dumper = dumper
        self.controller = controller
        environment.start()
        guard options.openPanel || options.recordTourPath != nil else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard let path = options.recordTourPath, let demoHover else { return controller.open() }
            guard let recorder = controller.recorder(writingTo: path) else { DemoTour.fail("the panel has no content view") }
            controller.open()
            _ = await model.open().value
            await DemoTour(model: model, recorder: recorder, hover: demoHover).run()
        }
    }
}
