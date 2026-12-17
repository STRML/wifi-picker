import AppKit
import SwiftUI
import WifiPickerCore

enum Metrics {
    static let columns = 3
    static let panelWidth: CGFloat = 750, gridInset: CGFloat = 12, columnSpacing: CGFloat = 6
    static let cellHeight: CGFloat = 30, rowPitch: CGFloat = 34, columnHeaderHeight: CGFloat = 26
    static let gridVerticalInset: CGFloat = 8, headerHeight: CGFloat = 86, footerHeight: CGFloat = 34
    static let separatorHeight: CGFloat = 1, minContentHeight: CGFloat = 176, maxHeightFraction: CGFloat = 0.7
    static let statusItemGap: CGFloat = 4, screenMargin: CGFloat = 8, cornerRadius: CGFloat = 12
    static let scrollerReserve: CGFloat = MainActor.assumeIsolated {
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy).rounded(.up)
    }
    static var cellWidth: CGFloat {
        let free = panelWidth - 2 * gridInset - scrollerReserve - CGFloat(columns - 1) * columnSpacing
        return (free / CGFloat(columns)).rounded(.down)
    }
    static var chromeHeight: CGFloat { headerHeight + footerHeight + 2 * separatorHeight }
    static func contentHeight(tallestColumnCount: Int) -> CGFloat {
        2 * gridVerticalInset + columnHeaderHeight + CGFloat(max(1, tallestColumnCount)) * rowPitch
    }
    static func panelHeight(tallestColumnCount: Int, maxHeight: CGFloat) -> CGFloat {
        let cap = max(minContentHeight, maxHeight - chromeHeight)
        return chromeHeight + min(max(contentHeight(tallestColumnCount: tallestColumnCount), minContentHeight), cap)
    }
}

@MainActor
final class PickerPanel: NSPanel {
    var keyHandler: (@MainActor (PanelKey) -> Bool)?
    var recordingScale: CGFloat?
    private var topEdge: CGFloat = 0
    private static let keys: [UInt16: PanelKey] = [
        53: .escape, 36: .confirm, 76: .confirm,
        123: .arrow(.left), 124: .arrow(.right), 125: .arrow(.down), 126: .arrow(.up),
    ]

    init<Content: View>(content: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Metrics.panelWidth, height: Metrics.minContentHeight),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.blendingMode = .behindWindow
        let r = Metrics.cornerRadius
        let edge = r * 2 + 1
        let mask = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        mask.resizingMode = .stretch
        effect.maskImage = mask
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            host.topAnchor.constraint(equalTo: effect.topAnchor),
            host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        contentView = effect
    }

    override var canBecomeKey: Bool { true }
    override var backingScaleFactor: CGFloat { recordingScale ?? super.backingScaleFactor }
    override var canBecomeMain: Bool { false }
    static func screen(containing rect: NSRect) -> NSScreen? { NSScreen.screens.first { $0.frame.intersects(rect) } }

    func place(under anchor: NSRect, height: CGFloat) {
        let vis = (Self.screen(containing: anchor) ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let left = min(
            max(anchor.midX - Metrics.panelWidth / 2, vis.minX + Metrics.screenMargin),
            vis.maxX - Metrics.panelWidth - Metrics.screenMargin
        )
        topEdge = min(anchor.minY - Metrics.statusItemGap, vis.maxY)
        setFrame(NSRect(x: left, y: topEdge - height, width: Metrics.panelWidth, height: height), display: true)
    }
    func growIfNeeded(to height: CGFloat) {
        guard height > frame.height else { return }
        setFrame(
            NSRect(x: frame.minX, y: topEdge - height, width: Metrics.panelWidth, height: height),
            display: true, animate: false
        )
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
           let key = Self.keys[event.keyCode], keyHandler?(key) == true { return }
        super.sendEvent(event)
    }
}
