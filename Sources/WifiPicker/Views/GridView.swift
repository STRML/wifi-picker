import SwiftUI
import WifiPickerCore

struct GridView: View {
    let model: PickerModel
    fileprivate static let space = "grid"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                HStack(alignment: .top, spacing: Metrics.columnSpacing) {
                    ForEach(model.columns, id: \.kind.rawValue) { columnView($0) }
                }
                .padding(.horizontal, Metrics.gridInset).padding(.vertical, Metrics.gridVerticalInset)
                .frame(maxWidth: .infinity, alignment: .leading).coordinateSpace(.named(Self.space))
            }.onChange(of: model.focusedSSID) { _, ssid in if let ssid { proxy.scrollTo(ssid) } }
        }
    }

    private func columnView(_ column: LayoutColumn) -> some View {
        let (title, symbol) = switch column.kind {
        case .hotspots: ("Hotspots", "personalhotspot")
        case .known: ("Known", "star.fill")
        case .other: ("Other", "wifi")
        }
        let w = Metrics.cellWidth
        return VStack(alignment: .leading, spacing: 0) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon).font(.ui(11, .semibold)).foregroundStyle(.secondary).lineLimit(1)
                .padding(.leading, 8).padding(.bottom, 4)
                .frame(width: w, alignment: .bottomLeading).frame(height: Metrics.columnHeaderHeight)
            if column.slots.isEmpty {
                Text("None nearby").font(.ui(12)).foregroundStyle(.tertiary).padding(.leading, 8)
                    .frame(width: w, height: Metrics.cellHeight, alignment: .leading)
                    .frame(height: Metrics.rowPitch, alignment: .top)
            }
            ForEach(column.slots, id: \.self) { ssid in
                if let cell = model.cell(for: ssid) {
                    CellView(model: model, column: column.kind, cell: cell, isCurrent: model.interface.ssid == ssid,
                             isFocused: model.focusedSSID == ssid, isJoining: model.joiningSSID == ssid)
                        .equatable().frame(height: Metrics.rowPitch, alignment: .top)
                } else { Color.clear.frame(height: Metrics.rowPitch) }
            }
        }.frame(width: w, alignment: .top)
    }
}

private struct CellView: View, Equatable {
    let model: PickerModel
    let column: ColumnKind
    let cell: LayoutCell
    let isCurrent, isFocused, isJoining: Bool
    @State private var hovering = false
    @Environment(\.captureCellFrames) private var captureCellFrames
    @Environment(\.demoHover) private var demoHover

    nonisolated static func == (l: Self, r: Self) -> Bool {
        l.model === r.model && l.column == r.column && l.cell.dimmed == r.cell.dimmed
            && l.cell.entry.ssid == r.cell.entry.ssid && l.cell.entry.secure == r.cell.entry.secure
            && l.cell.entry.signal == r.cell.entry.signal
            && l.isCurrent == r.isCurrent && l.isFocused == r.isFocused && l.isJoining == r.isJoining
    }

    var body: some View {
        let e = cell.entry, interactive = !cell.dimmed
        let value = [e.secure ? "Secured" : "Open", isCurrent ? "Connected" : nil,
                     cell.dimmed ? "Out of range" : nil].compactMap { $0 }.joined(separator: ", ")
        Button { model.activate(e.ssid) } label: {
            HStack(spacing: 4) {
                Text(e.ssid).font(.ui(13)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                ZStack {
                    if isCurrent { icon("checkmark", 11, .bold) } else if e.secure { icon("lock.fill", 10) }
                }.foregroundStyle(.secondary).frame(width: 12, height: 16)
                ZStack {
                    if isJoining { spinner(.mini) } else {
                        Image(systemName: "wifi", variableValue: e.signal)
                            .symbolRenderingMode(.hierarchical).font(.ui(13))
                    }
                }.frame(width: 18, height: 16)
            }
            .padding(.horizontal, 8)
            .frame(width: Metrics.cellWidth, height: Metrics.cellHeight).contentShape(Rectangle())
        }
        .buttonStyle(CellButtonStyle(
            isCurrent: isCurrent, isFocused: isFocused, hovering: (hovering || demoHover?.ssid == e.ssid) && interactive
        ))
        .focusEffectDisabled().disabled(!interactive).opacity(cell.dimmed ? 0.4 : 1).onHover { hovering = $0 }
        .background {
            if captureCellFrames {
                GeometryReader { g in
                    Color.clear.preference(key: CellFramesKey.self, value: [e.ssid: CellFrames(
                        column: "\(column)", window: g.frame(in: .global), grid: g.frame(in: .named(GridView.space))
                    )])
                }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(e.ssid)
        .accessibilityValue(value).accessibilityAddTraits(.isButton)
    }
}

private struct CellButtonStyle: ButtonStyle {
    let isCurrent, isFocused, hovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        configuration.label.background {
            ZStack {
                if isCurrent { shape.fill(Color.accentColor.opacity(0.2)) }
                if hovering { shape.fill(.quaternary) }
                if configuration.isPressed { shape.fill(.tertiary) }
            }
        }.overlay { if isFocused { shape.strokeBorder(Color.accentColor, lineWidth: 2) } }
    }
}
