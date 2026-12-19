import SwiftUI
import UIKit
import Combine
import AVFAudio

private enum DSPKey {
    static let master = "spotifyglass.dsp"
    static let postGain = "spotifyglass.dsp.postGain"
    static let limiterThreshold = "spotifyglass.dsp.limiterThreshold"
    static let limiterRelease = "spotifyglass.dsp.limiterRelease"
    static let compander = "spotifyglass.dsp.compander"
    static let companderTime = "spotifyglass.dsp.compander.time"
    static let companderGains = "spotifyglass.dsp.compander.gains"
    static let bass = "spotifyglass.dsp.bass"
    static let bassGain = "spotifyglass.dsp.bass.gain"
    static let equalizer = "spotifyglass.dsp.eq"
    static let equalizerGains = "spotifyglass.dsp.eq.gains"
    static let graphicEQ = "spotifyglass.dsp.geq"
    static let convolver = "spotifyglass.dsp.convolver"
    static let convolverMode = "spotifyglass.dsp.convolver.mode"
    static let ddc = "spotifyglass.dsp.ddc"
    static let liveprog = "spotifyglass.dsp.liveprog"
    static let reverb = "spotifyglass.dsp.reverb"
    static let reverbPreset = "spotifyglass.dsp.reverb.preset"
    static let reverbAmount = "spotifyglass.dsp.reverb.amount"
    static let stereo = "spotifyglass.dsp.wide"
    static let stereoLevel = "spotifyglass.dsp.wide.level"
    static let eightD = "spotifyglass.dsp.8d"
    static let eightDSpeed = "spotifyglass.dsp.8d.speed"
    static let eightDDepth = "spotifyglass.dsp.8d.depth"
    static let eightDPattern = "spotifyglass.dsp.8d.pattern"
    static let crossfeed = "spotifyglass.dsp.crossfeed"
    static let crossfeedMode = "spotifyglass.dsp.crossfeed.mode"
    static let tube = "spotifyglass.dsp.tube"
    static let tubeDrive = "spotifyglass.dsp.tube.drive"
    static let spatial = "spotifyglass.dsp.spatial"
    static let spatialWidth = "spotifyglass.dsp.spatial.width"
    static let spatialDepth = "spotifyglass.dsp.spatial.depth"
    static let spatialFocus = "spotifyglass.dsp.spatial.focus"
    static let spatialProfile = "spotifyglass.dsp.spatial.profile"
}

private struct DSPControl: Identifiable {
    enum Kind {
        case slider(key: String, unit: String, multiplier: Double)
        case choice(key: String, options: [String])
        case curve(key: String, limit: Double)
        case page(DSPDestination)
        case outputRoute
    }
    // Stable identity keeps sliders alive while parent state refreshes during a drag.
    var id: String { title }
    let title: String
    let kind: Kind
}

private enum DSPDestination {
    case graphicEQ
    case impulseResponse
    case ddc
    case liveprog
}

private struct DSPEffect: Identifiable {
    let id: String
    let key: String?
    let title: String
    let symbol: String
    let controls: [DSPControl]
}

private func dspEffects() -> [DSPEffect] {
    let convolverModes = SGDSPConvolverModeNames() ?? ["Original", "Trimmed", "Minimum phase"]
    let reverbPresets = SGDSPReverbPresetNames() ?? ["Ambience", "Small room", "Medium room", "Large room", "Chamber", "Plate", "Small hall", "Large hall", "Cathedral"]
    let crossfeedModes = SGDSPCrossfeedModeNames() ?? ["Jan Meier", "Chu Moy", "Default"]
    return [
        DSPEffect(id: "output", key: nil, title: "Output stage", symbol: "speaker.wave.2.fill", controls: [
            DSPControl(title: "Post gain", kind: .slider(key: DSPKey.postGain, unit: " dB", multiplier: 1)),
            DSPControl(title: "Limiter threshold", kind: .slider(key: DSPKey.limiterThreshold, unit: " dB", multiplier: 1)),
            DSPControl(title: "Limiter release", kind: .slider(key: DSPKey.limiterRelease, unit: " ms", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.compander, key: DSPKey.compander, title: "Multiband compander", symbol: "slider.vertical.3", controls: [
            DSPControl(title: "Band response", kind: .curve(key: DSPKey.companderGains, limit: 1)),
            DSPControl(title: "Release", kind: .slider(key: DSPKey.companderTime, unit: " s", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.bass, key: DSPKey.bass, title: "Low-frequency gain", symbol: "waveform", controls: [
            DSPControl(title: "Gain limit", kind: .slider(key: DSPKey.bassGain, unit: " dB", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.equalizer, key: DSPKey.equalizer, title: "Equalizer", symbol: "slider.horizontal.3", controls: [
            DSPControl(title: "Frequency response", kind: .curve(key: DSPKey.equalizerGains, limit: 12))
        ]),
        DSPEffect(id: DSPKey.graphicEQ, key: DSPKey.graphicEQ, title: "Graphic EQ", symbol: "chart.xyaxis.line", controls: [
            DSPControl(title: "Response curve", kind: .page(.graphicEQ))
        ]),
        DSPEffect(id: DSPKey.convolver, key: DSPKey.convolver, title: "Convolver", symbol: "waveform.path", controls: [
            DSPControl(title: "Impulse response", kind: .page(.impulseResponse)),
            DSPControl(title: "Phase mode", kind: .choice(key: DSPKey.convolverMode, options: convolverModes))
        ]),
        DSPEffect(id: DSPKey.ddc, key: DSPKey.ddc, title: "ViPER DDC", symbol: "headphones", controls: [
            DSPControl(title: "Correction file", kind: .page(.ddc))
        ]),
        DSPEffect(id: DSPKey.liveprog, key: DSPKey.liveprog, title: "Liveprog", symbol: "chevron.left.forwardslash.chevron.right", controls: [
            DSPControl(title: "Audio script", kind: .page(.liveprog))
        ]),
        DSPEffect(id: DSPKey.reverb, key: DSPKey.reverb, title: "Reverb", symbol: "building.2", controls: [
            DSPControl(title: "Room", kind: .choice(key: DSPKey.reverbPreset, options: reverbPresets)),
            DSPControl(title: "Wet mix", kind: .slider(key: DSPKey.reverbAmount, unit: "%", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.stereo, key: DSPKey.stereo, title: "Stereo width", symbol: "arrow.left.and.right", controls: [
            DSPControl(title: "Width", kind: .slider(key: DSPKey.stereoLevel, unit: "%", multiplier: 2))
        ]),
        DSPEffect(id: DSPKey.eightD, key: DSPKey.eightD, title: "8D audio", symbol: "arrow.triangle.2.circlepath", controls: [
            DSPControl(title: "Rotation rate", kind: .slider(key: DSPKey.eightDSpeed, unit: " Hz", multiplier: 1)),
            DSPControl(title: "Depth", kind: .slider(key: DSPKey.eightDDepth, unit: "%", multiplier: 100)),
            DSPControl(title: "Motion pattern", kind: .choice(key: DSPKey.eightDPattern, options: ["Circular orbit", "Pendulum sweep", "Wide stage"]))
        ]),
        DSPEffect(id: DSPKey.crossfeed, key: DSPKey.crossfeed, title: "Crossfeed", symbol: "ear", controls: [
            DSPControl(title: "Preset", kind: .choice(key: DSPKey.crossfeedMode, options: crossfeedModes))
        ]),
        DSPEffect(id: DSPKey.spatial, key: DSPKey.spatial, title: "Taurus Spatial", symbol: "waveform.path", controls: [
            DSPControl(title: "Output", kind: .outputRoute),
            DSPControl(title: "Profile", kind: .choice(key: DSPKey.spatialProfile, options: ["Music", "Cinema", "Vocal", "Gaming", "Headphones", "AirPlay"])),
            DSPControl(title: "Width", kind: .slider(key: DSPKey.spatialWidth, unit: "%", multiplier: 1)),
            DSPControl(title: "Depth", kind: .slider(key: DSPKey.spatialDepth, unit: "%", multiplier: 1)),
            DSPControl(title: "Vocal focus", kind: .slider(key: DSPKey.spatialFocus, unit: "%", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.tube, key: DSPKey.tube, title: "Tube saturation", symbol: "flame", controls: [
            DSPControl(title: "Drive", kind: .slider(key: DSPKey.tubeDrive, unit: " dB", multiplier: 1))
        ])
    ]
}

private struct AudioEffectsRootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var masterOn = SGDSPSwitch(DSPKey.master)
    @State private var status = SGDSPStatus() ?? "Ready"
    @State private var expanded = Set<String>()
    @State private var revision = 0
    @State private var presentedController: UIViewController?
    @State private var showResetConfirmation = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var effects: [DSPEffect] {
        _ = revision
        return dspEffects()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                masterCard
                HStack(alignment: .firstTextBaseline) {
                    Text("Effects")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(effects.filter { $0.key != nil && SGDSPSwitch($0.key!) }.count) active")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 22)
                .padding(.bottom, 8)
                ForEach(effects) { effect in
                    VStack(spacing: 0) {
                        EffectCard(
                            effect: effect,
                            enabled: effect.key.map { SGDSPSwitch($0) } ?? true,
                            expanded: Binding(
                                get: { expanded.contains(effect.id) },
                                set: { value in
                                    if value { expanded.insert(effect.id) } else { expanded.remove(effect.id) }
                                }
                            ),
                            reduceMotion: reduceMotion,
                            onToggle: { value in
                                guard let key = effect.key else { return }
                                SGDSPSetSwitch(key, value)
                                if value { expanded.insert(effect.id) } else { expanded.remove(effect.id) }
                                refresh()
                            },
                            onOpenPage: { destination in open(destination) },
                            onChanged: refresh
                        )
                        if effect.id != effects.last?.id {
                            Divider().overlay(Color.primary.opacity(0.12)).padding(.leading, 28)
                        }
                    }
                }
                credits
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 34)
        }
        .background(Color(uiColor: SGCustomBackgroundIsEnabled() ? .clear : SGPageBackground()).ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 76) }
        .onAppear {
            expanded.insert("output")
            for effect in dspEffects() where effect.key.map({ SGDSPSwitch($0) }) == true {
                expanded.insert(effect.id)
            }
        }
        .onReceive(timer) { _ in
            status = SGDSPStatus() ?? "Ready"
            revision &+= 1
        }
        .alert("Reset all effects?", isPresented: $showResetConfirmation) {
            Button("Reset", role: .destructive) {
                SGDSPResetAll()
                expanded = ["output"]
                masterOn = SGDSPSwitch(DSPKey.master)
                refresh()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every effect will be disabled and its values restored. Your imported audio files and the master switch will be preserved.")
        }
        .sheet(item: Binding(
            get: { presentedController.map(ControllerItem.init) },
            set: { presentedController = $0?.controller }
        )) { item in
            LegacyDSPController(controller: item.controller)
                .ignoresSafeArea()
                .presentationDetents([.large])
        }
    }

    private var masterCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color(uiColor: SGAccentMark()))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text("DSP engine")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    if status != "Ready" {
                        Text(status)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Toggle("DSP engine", isOn: Binding(
                    get: { masterOn },
                    set: { value in
                        masterOn = value
                        SGDSPSetSwitch(DSPKey.master, value)
                        refresh()
                    }
                ))
                .labelsHidden()
                .tint(Color(uiColor: SGAccentMark()))
            }
            .padding(.vertical, 14)
            HStack {
                Button {
                    present(SGDSPPresetsPage())
                } label: {
                    Label("Presets", systemImage: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(uiColor: SGAccentMark()))
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    showResetConfirmation = true
                } label: {
                    Text("Reset effects")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(uiColor: SGRed()))
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 14)
            Divider().overlay(Color.primary.opacity(0.16))
        }
    }

    private var credits: some View {
        Text("Crossfeed uses libbs2b. Liveprog runs on EEL2 from Cockos' WDL.")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private func refresh() {
        masterOn = SGDSPSwitch(DSPKey.master)
        status = SGDSPStatus() ?? "Ready"
        revision &+= 1
    }

    private func present(_ controller: UIViewController?) {
        guard let controller else { return }
        presentedController = controller
    }

    private func open(_ destination: DSPDestination) {
        switch destination {
        case .graphicEQ: present(SGDSPGraphicEqPage())
        case .impulseResponse: present(SGDSPLibraryPage(SGDSPFileKind(rawValue: 0)!))
        case .ddc: present(SGDSPLibraryPage(SGDSPFileKind(rawValue: 1)!))
        case .liveprog: present(SGDSPLibraryPage(SGDSPFileKind(rawValue: 2)!))
        }
    }
}

private struct ControllerItem: Identifiable {
    let controller: UIViewController
    var id: ObjectIdentifier { ObjectIdentifier(controller) }
    init(_ controller: UIViewController) { self.controller = controller }
}

private struct LegacyDSPController: UIViewControllerRepresentable {
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: controller)
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

private struct EffectCard: View {
    let effect: DSPEffect
    let enabled: Bool
    @Binding var expanded: Bool
    let reduceMotion: Bool
    let onToggle: (Bool) -> Void
    let onOpenPage: (DSPDestination) -> Void
    let onChanged: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: effect.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                Text(effect.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if effect.key != nil {
                    Toggle(effect.title, isOn: Binding(get: { enabled }, set: onToggle))
                        .labelsHidden()
                        .tint(Color(uiColor: SGAccentMark()))
                } else {
                    Text("Always on")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                        expanded.toggle()
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .frame(width: 28, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Collapse \(effect.title)" : "Expand \(effect.title)")
            }
            .padding(.vertical, 13)

            if expanded {
                Divider().overlay(Color.primary.opacity(0.10))
                VStack(spacing: 0) {
                    ForEach(effect.controls) { control in
                        DSPControlView(control: control, tint: Color(uiColor: SGAccentMark()), onOpenPage: onOpenPage, onChanged: onChanged)
                        if control.id != effect.controls.last?.id {
                            Divider().overlay(Color.primary.opacity(0.08)).padding(.leading, 12)
                        }
                    }
                    if let key = effect.key,
                       [DSPKey.graphicEQ, DSPKey.convolver, DSPKey.ddc, DSPKey.liveprog].contains(key),
                       let error = SGDSPError(key), !error.isEmpty {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "exclamationmark.triangle")
                            Text("Not applied · \(error)")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color(uiColor: SGRed()))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                    }
                }
                .padding(.leading, 32)
                .padding(.bottom, 10)
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
    }
}

private struct DSPControlView: View {
    let control: DSPControl
    let tint: Color
    let onOpenPage: (DSPDestination) -> Void
    let onChanged: () -> Void

    var body: some View {
        switch control.kind {
        case let .slider(key, unit, multiplier):
            let range = SGDSPRangeFor(key)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(control.title).font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(valueText(SGDSPNumber(key), unit: unit, multiplier: multiplier))
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(tint)
                }
                Slider(value: Binding(
                    get: { SGDSPNumber(key) },
                    set: { SGDSPSetNumber(key, $0); onChanged() }
                ), in: range.min...range.max, step: max(range.step, 0.001))
                .tint(tint)
            }
            .padding(.vertical, 10)
        case let .choice(key, options):
            HStack {
                Text(control.title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Picker(control.title, selection: Binding(
                    get: { Int(SGDSPNumber(key).rounded()) },
                    set: { SGDSPSetNumber(key, Double($0)); onChanged() }
                )) {
                    ForEach(options.indices, id: \.self) { index in
                        Text(options[index]).tag(index)
                    }
                }
                .labelsHidden()
                .tint(tint)
                .pickerStyle(.menu)
            }
            .padding(.vertical, 3)
        case let .curve(key, limit):
            VStack(alignment: .leading, spacing: 8) {
                Text(control.title).font(.system(size: 12, weight: .semibold))
                GainCurveEditor(key: key, limit: limit, tint: tint, onChanged: onChanged)
                    .frame(height: 124)
            }
            .padding(.vertical, 10)
        case .outputRoute:
            HStack(spacing: 10) {
                Text("Output").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(currentOutputRoute())
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.vertical, 9)
        case let .page(destination):
            Button { onOpenPage(destination) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(control.title).font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                        if let detail = pageDetail(destination) {
                            Text(detail).font(.system(size: 12, weight: .regular)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
                }
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func valueText(_ value: Double, unit: String, multiplier: Double) -> String {
        let shown = value * multiplier
        let decimals = abs(shown.rounded() - shown) < 0.001 ? 0 : 1
        return String(format: "%.*f%@", decimals, shown, unit)
    }
}



private func currentOutputRoute() -> String {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    guard !outputs.isEmpty else { return "Not available" }
    return outputs.map { output in
        switch output.portType.rawValue {
        case "Headphones": return "Wired headphones"
        case "BluetoothA2DPOutput": return "Bluetooth headphones"
        case "BluetoothHFP": return "Bluetooth headset"
        case "BluetoothLE": return "Bluetooth LE"
        case "AirPlay": return "AirPlay"
        case "BuiltInSpeaker": return "iPhone speaker"
        case "BuiltInReceiver": return "iPhone receiver"
        case "USBAudio": return "USB audio"
        case "HDMI": return "HDMI"
        case "CarAudio": return "Car audio"
        case "LineOut": return "Line out"
        default: return output.portName
        }
    }.joined(separator: ", ")
}

private func pageDetail(_ destination: DSPDestination) -> String? {
    switch destination {
    case .graphicEQ:
        let source = SGDSPString("spotifyglass.dsp.geq.nodes") ?? ""
        let count = source.components(separatedBy: ";").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        return count > 1 ? "\(count) points" : nil
    case .impulseResponse:
        return SGDSPChosenFile(SGDSPFileKind(rawValue: 0)!)
    case .ddc:
        return SGDSPChosenFile(SGDSPFileKind(rawValue: 1)!)
    case .liveprog:
        return SGDSPChosenFile(SGDSPFileKind(rawValue: 2)!)
    }
}

private struct GainCurveEditor: View {
    let key: String
    let limit: Double
    let tint: Color
    let onChanged: () -> Void
    @State private var gains: [Double] = []

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            Canvas { context, canvasSize in
                for step in 0...4 {
                    let y = CGFloat(step) * canvasSize.height / 4
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: canvasSize.width, y: y))
                    context.stroke(grid, with: .color(.secondary.opacity(step == 2 ? 0.35 : 0.14)), lineWidth: 1)
                }
                guard gains.count > 1 else { return }
                var curve = Path()
                for index in gains.indices {
                    let point = CGPoint(
                        x: CGFloat(index) * canvasSize.width / CGFloat(gains.count - 1),
                        y: canvasSize.height * (0.5 - CGFloat(gains[index] / (limit * 2)))
                    )
                    if index == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
                }
                context.stroke(curve, with: .color(tint), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                for index in gains.indices {
                    let point = CGPoint(
                        x: CGFloat(index) * canvasSize.width / CGFloat(gains.count - 1),
                        y: canvasSize.height * (0.5 - CGFloat(gains[index] / (limit * 2)))
                    )
                    let dot = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
                    context.fill(Path(ellipseIn: dot), with: .color(tint))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard gains.count > 1, size.width > 0, size.height > 0 else { return }
                let fraction = min(1, max(0, value.location.x / size.width))
                let index = min(gains.count - 1, max(0, Int((fraction * CGFloat(gains.count - 1)).rounded())))
                let normalized = 0.5 - min(1, max(0, value.location.y / size.height))
                gains[index] = min(limit, max(-limit, Double(normalized) * limit * 2))
                SGDSPSetGains(key, gains.map { NSNumber(value: $0) })
                onChanged()
            })
            .onAppear { load() }
        }
    }

    private func load() {
        gains = (SGDSPGains(key) ?? []).map(\.doubleValue)
    }
}

@objc(SGAudioEffectsSwiftUIFactory)
public final class SGAudioEffectsSwiftUIFactory: NSObject {
    @objc public static func makePage() -> UIViewController {
        let controller = UIHostingController(rootView: AudioEffectsRootView())
        controller.title = "Audio Effects"
        controller.view.backgroundColor = SGCustomBackgroundIsEnabled() ? .clear : SGPageBackground()
        return controller
    }
}
