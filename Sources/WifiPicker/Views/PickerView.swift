import AppKit
import SwiftUI
import WifiPickerCore

extension Font { static func ui(_ s: CGFloat, _ w: Weight = .regular) -> Font { .system(size: s, weight: w) } }
func icon(_ n: String, _ s: CGFloat, _ w: Font.Weight = .regular) -> some View { Image(systemName: n).font(.ui(s, w)) }
func spinner(_ s: ControlSize) -> some View { ProgressView().controlSize(s) }

struct PickerRootView: View {
    let model: PickerModel
    var frameDumper: FrameDumper? = nil
    var demoHover: DemoHover? = nil

    var body: some View {
        let showsGrid = model.mode == .networks
        let sep = Rectangle().fill(.separator).frame(height: Metrics.separatorHeight)
        VStack(spacing: 0) {
            HeaderView(model: model).frame(height: Metrics.headerHeight)
            sep
            GridView(model: model)
                .opacity(showsGrid ? 1 : 0).allowsHitTesting(showsGrid).accessibilityHidden(!showsGrid)
                .overlay { emptyOverlay }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay { if let req = model.passwordRequest { PasswordSheet(model: model, request: req) } }
            sep
            footer.frame(height: Metrics.footerHeight)
        }
        .frame(width: Metrics.panelWidth).frame(maxHeight: .infinity, alignment: .top)
        .transaction { $0.animation = nil }.captureCellFrames(using: frameDumper).environment(\.demoHover, demoHover)
    }

    @ViewBuilder private var emptyOverlay: some View {
        let spec: (String, String, String, () -> Void)? = switch model.mode {
        case .networks: nil
        case .wifiOff: ("wifi.slash", "Wi-Fi is off", "Turn Wi-Fi On", { model.setPower(true) })
        case .locationNeeded(let a):
            ("location.slash", "Wi-Fi Picker needs Location access to read network names.",
             a == .undetermined ? "Allow Location Access" : "Allow in System Settings",
             { a == .undetermined ? model.requestLocation() : SystemSettings.openLocationPrivacy() })
        }
        if let (symbol, msg, title, action) = spec {
            VStack(spacing: 10) {
                icon(symbol, 26, .light).foregroundStyle(.secondary)
                Text(msg).font(.ui(13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(title, action: action)
            }.padding(.horizontal, 40).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Button { SystemSettings.openWiFi() } label: {
                Text("Wi-Fi Settings…").font(.ui(13)).frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .padding(.horizontal, 8).contentShape(Rectangle())
            }.buttonStyle(MenuRowStyle())
            Button { NSApp.terminate(nil) } label: { icon("power", 12, .medium).frame(width: 26, height: 26) }
                .buttonStyle(MenuRowStyle()).foregroundStyle(.secondary)
                .help("Quit Wi-Fi Picker").accessibilityLabel("Quit Wi-Fi Picker")
        }.padding(.horizontal, 6)
    }
}

private struct HeaderView: View {
    let model: PickerModel

    var body: some View {
        let iface = model.interface, connected = iface.powerOn && iface.ssid != nil
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(connected ? Color.accentColor : .primary.opacity(0.12))
                    icon(iface.powerOn ? "wifi" : "wifi.slash", 15, .semibold)
                        .foregroundStyle(connected ? .white : .secondary)
                }.frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title).font(.ui(14, .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Text(model.statusLine).font(.ui(11)).lineLimit(1)
                            .foregroundStyle(model.statusIsError ? Color.red : .secondary)
                        ZStack { if model.isBusy { spinner(.mini) } }.frame(width: 12, height: 12)
                    }.frame(height: 14)
                }
                Spacer(minLength: 8)
                Button { model.rescan() } label: {
                    ZStack {
                        if model.scanning { spinner(.small) } else { icon("arrow.clockwise", 13, .medium) }
                    }.frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless).focusEffectDisabled().disabled(!model.canRescan)
                .keyboardShortcut("r").help("Rescan").accessibilityLabel("Rescan")
                Toggle("Wi-Fi", isOn: Binding(get: { model.displayedPower }, set: { model.setPower($0) }))
                    .labelsHidden().toggleStyle(AccentSwitchStyle())
            }
            statsRow
        }.padding(.horizontal, 14)
    }

    private var statsRow: some View {
        HStack(spacing: 6) {
            if let s = model.stats {
                let tint: Color = s.rssi >= -60 ? .green : s.rssi >= -72 ? .yellow : .orange
                let ch = [s.channel.map { "Ch \($0)" }, s.band, s.width].compactMap { $0 }.joined(separator: " · ")
                let rate = "\(Int(s.txRate.rounded())) Mbps"
                chip("cellularbars", "\(s.rssi) dBm", tint: tint)
                chip("waveform", "SNR \(s.snr) dB")
                chip("dot.radiowaves.left.and.right", ch)
                chip("speedometer", s.standard.map { "\($0) · \(rate)" } ?? rate)
                if let ip = s.ipv4 { chip("network", s.router.map { "\(ip) → \($0)" } ?? ip) }
            } else { Text("Not connected").font(.ui(11)).foregroundStyle(.tertiary) }
            Spacer(minLength: 0)
        }.frame(height: 20).lineLimit(1)
    }

    private func chip(_ symbol: String, _ text: String, tint: Color = .secondary) -> some View {
        HStack(spacing: 4) {
            icon(symbol, 9, .semibold).foregroundStyle(tint)
            Text(text).font(.ui(11, .medium).monospacedDigit()).foregroundStyle(.secondary)
        }.padding(.horizontal, 7).frame(height: 20).background(Capsule().fill(.quaternary.opacity(0.6))).fixedSize()
    }
}

private struct PasswordSheet: View {
    let model: PickerModel
    let request: PasswordRequest
    @State private var password = ""
    @FocusState private var focused: Bool

    var body: some View {
        let joining = model.joiningSSID != nil
        ZStack(alignment: .bottom) {
            Rectangle().fill(.black.opacity(0.18)).contentShape(Rectangle()).onTapGesture {}
            VStack(alignment: .leading, spacing: 8) {
                Text("Password for “\(request.ssid)”").font(.ui(13, .semibold)).lineLimit(1).truncationMode(.middle)
                SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
                    .focused($focused).disabled(joining).onSubmit { model.submitPassword(password) }
                HStack(spacing: 8) {
                    Text(request.error ?? " ").font(.ui(11)).foregroundStyle(.red).lineLimit(1).frame(height: 14)
                    Spacer()
                    Button("Cancel") { model.dismissPasswordRequest() }.disabled(joining)
                    Button { model.submitPassword(password) } label: {
                        ZStack { if joining { spinner(.small) } else { Text("Join") } }.frame(width: 44)
                    }.buttonStyle(.borderedProminent).disabled(password.isEmpty || joining)
                }
            }
            .padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
            .padding(12).onAppear { focused = true }.onChange(of: request.error) { _, _ in focused = true }
        }.id(request.ssid)
    }
}

private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(config: configuration) }
    private struct Row: View {
        let config: Configuration
        @State private var hovering = false
        var body: some View {
            config.label.background {
                if config.isPressed || hovering {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary).opacity(config.isPressed ? 1 : 0.8)
                }
            }.onHover { hovering = $0 }.focusEffectDisabled()
        }
    }
}

// System switch renders grey while inactive (always true on a non-activating panel).
private struct AccentSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: .leading) {
                Capsule().fill(on ? Color.accentColor : .primary.opacity(0.18))
                Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    .frame(width: 18, height: 18).offset(x: on ? 18 : 2)
            }.frame(width: 38, height: 22).animation(.easeOut(duration: 0.15), value: on)
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .accessibilityAddTraits(.isToggle).accessibilityValue(on ? "On" : "Off")
    }
}
