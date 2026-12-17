import AppKit
import Observation
import WifiPickerCore

enum SystemSettings {
    static func openLocationPrivacy() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
    }
    static func openWiFi() { open("x-apple.systempreferences:com.apple.wifi-settings-extension") }
    private static func open(_ addr: String) { if let url = URL(string: addr) { NSWorkspace.shared.open(url) } }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var model: PickerModel?
    private var panel: PickerPanel?
    private var clickMonitor: Any?
    private var activeObserver: NSObjectProtocol?
    private var closesOnOutsideClick = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        let flag = { (n: String) -> String? in
            args.firstIndex(of: n).flatMap { i in args.indices.contains(i + 1) ? args[i + 1] : nil }
        }
        let tourPath = flag("--record-tour")
        let dumpPath = flag("--dump-frames")
        let env: any PickerEnvironment = (tourPath != nil || args.contains("--demo"))
            ? DemoEnvironment(latency: tourPath == nil ? .zero : DemoTour.latency) : MacWiFiEnvironment()
        let model = PickerModel(environment: env)
        let dumper = dumpPath.map(FrameDumper.init)
        if let dumper { model.onScanFinished = { dumper.scanFinished() } }
        let demoHover = tourPath == nil ? nil : DemoHover()
        let panel = PickerPanel(content: PickerRootView(model: model, frameDumper: dumper, demoHover: demoHover))
        panel.keyHandler = { [weak model] in model?.handleKey($0) ?? false }
        model.onPanelEvent = { [weak self] in self?.handlePanelEvent($0) }
        self.model = model
        self.panel = panel
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        observeIcon()
        env.start()
        guard args.contains("--open-panel") || tourPath != nil else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard let tourPath, let demoHover else {
                if anchorRect() != nil { model.open() }
                return
            }
            closesOnOutsideClick = false
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.recordingScale = DemoTour.scale
            if anchorRect() != nil { _ = await model.open().value }
            await DemoTour(model: model, panel: panel, directory: tourPath, hover: demoHover).run()
        }
    }

    private func handlePanelEvent(_ event: PanelLifecycleEvent) {
        guard let panel, let model else { return }
        switch event {
        case .opened:
            guard let anchor = anchorRect() else { return model.close() }
            panel.place(under: anchor, height: panelHeight(on: PickerPanel.screen(containing: anchor)))
            panel.makeKeyAndOrderFront(nil)
            installMonitors()
        case .layoutGrew:
            panel.growIfNeeded(to: panelHeight(on: panel.screen))
        case .closed:
            panel.orderOut(nil)
            removeMonitors()
        }
    }

    @objc private func statusItemClicked() {
        guard let model, let panel else { return }
        let ev = NSApp.currentEvent
        if ev?.type == .rightMouseUp || ev?.modifierFlags.contains(.control) == true {
            model.close()
            let menu = NSMenu()
            menu.addItem(
                withTitle: "Quit Wi-Fi Picker", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
            )
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
            return
        }
        switch model.panelPhase {
        case .closed: if anchorRect() != nil { model.open() }
        case .opening: model.close()
        case .open: panel.isVisible ? model.close() : panel.makeKeyAndOrderFront(nil)
        }
    }

    private func panelHeight(on screen: NSScreen?) -> CGFloat {
        let maxH = ((screen ?? NSScreen.main)?.visibleFrame.height ?? 900) * Metrics.maxHeightFraction
        return Metrics.panelHeight(tallestColumnCount: model?.tallestColumnCount ?? 0, maxHeight: maxH)
    }
    private func anchorRect() -> NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
    private func installMonitors() {
        guard closesOnOutsideClick, clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            let pt = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self else { return }
                let inside = self.statusItem.button?.window?.frame.contains(pt) == true
                    || self.anchorRect()?.contains(pt) == true
                    || (self.panel?.isVisible == true && self.panel?.frame.contains(pt) == true)
                if !inside { self.model?.close() }
            }
        }
        activeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            Task { @MainActor in self?.model?.close() }
        }
    }
    private func removeMonitors() {
        clickMonitor.map(NSEvent.removeMonitor)
        clickMonitor = nil
        activeObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
        activeObserver = nil
    }
    private func observeIcon() {
        guard let state = withObservationTracking({ model?.interface }, onChange: { [weak self] in
            Task { @MainActor in self?.observeIcon() }
        }) else { return }
        let image = NSImage(
            systemSymbolName: state.powerOn ? "wifi" : "wifi.slash",
            variableValue: state.rssi.map(SignalLevel.value(forRSSI:)) ?? 0, accessibilityDescription: "Wi-Fi"
        )
        image?.isTemplate = true
        statusItem.button?.image = image
    }
}

let app = NSApplication.shared
let delegate = AppController()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
