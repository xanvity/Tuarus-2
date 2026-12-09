import SwiftUI
import UIKit
import Combine
import QuartzCore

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
}

private struct DSPControl: Identifiable {
    enum Kind {
        case slider(key: String, unit: String, multiplier: Double)
        case choice(key: String, options: [String])
        case curve(key: String, limit: Double)
        case page(detail: String, destination: DSPDestination)
    }
    // Stable identity is essential: slider updates refresh the parent view while dragging.
    // A fresh UUID here recreated the Slider on every value change and interrupted the gesture.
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
    let subtitle: String
    let symbol: String
    let tint: Color
    let controls: [DSPControl]
}

private func dspEffects() -> [DSPEffect] {
    let convolverModes = SGDSPConvolverModeNames() ?? ["Original", "Trimmed", "Minimum phase"]
    let reverbPresets = SGDSPReverbPresetNames() ?? ["Ambience", "Small room", "Medium room", "Large room", "Chamber", "Plate", "Small hall", "Large hall", "Cathedral"]
    let crossfeedModes = SGDSPCrossfeedModeNames() ?? ["Jan Meier", "Chu Moy", "Default"]
    return [
        DSPEffect(id: "output", key: nil, title: "Output control", subtitle: "Gain and limiter · always active", symbol: "speaker.wave.2.fill", tint: Color(red: 0.22, green: 0.60, blue: 1.0), controls: [
            DSPControl(title: "Post gain", kind: .slider(key: DSPKey.postGain, unit: " dB", multiplier: 1)),
            DSPControl(title: "Limiter threshold", kind: .slider(key: DSPKey.limiterThreshold, unit: " dB", multiplier: 1)),
            DSPControl(title: "Limiter release", kind: .slider(key: DSPKey.limiterRelease, unit: " ms", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.compander, key: DSPKey.compander, title: "Multiband compander", subtitle: "Shape the dynamics across seven frequency bands", symbol: "slider.vertical.3", tint: Color(red: 0.49, green: 0.36, blue: 1), controls: [
            DSPControl(title: "Band response", kind: .curve(key: DSPKey.companderGains, limit: 1)),
            DSPControl(title: "Release", kind: .slider(key: DSPKey.companderTime, unit: " s", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.bass, key: DSPKey.bass, title: "Bass boost", subtitle: "Add weight and depth to the low end", symbol: "waveform", tint: Color(red: 0.96, green: 0.22, blue: 0.52), controls: [
            DSPControl(title: "Maximum gain", kind: .slider(key: DSPKey.bassGain, unit: " dB", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.equalizer, key: DSPKey.equalizer, title: "Equalizer", subtitle: "15-band tone shaping", symbol: "slider.horizontal.3", tint: Color(red: 0.13, green: 0.78, blue: 0.39), controls: [
            DSPControl(title: "Frequency response", kind: .curve(key: DSPKey.equalizerGains, limit: 12))
        ]),
        DSPEffect(id: DSPKey.graphicEQ, key: DSPKey.graphicEQ, title: "Graphic EQ", subtitle: "Import and edit detailed AutoEq-style curves", symbol: "chart.xyaxis.line", tint: Color(red: 0.96, green: 0.62, blue: 0.08), controls: [
            DSPControl(title: "Response curve", kind: .page(detail: "Edit custom frequency nodes", destination: .graphicEQ))
        ]),
        DSPEffect(id: DSPKey.convolver, key: DSPKey.convolver, title: "Convolver", subtitle: "Apply recorded rooms and speaker responses", symbol: "waveform.path", tint: Color(red: 0.15, green: 0.46, blue: 0.99), controls: [
            DSPControl(title: "Impulse response", kind: .page(detail: "Choose an impulse response file", destination: .impulseResponse)),
            DSPControl(title: "Optimization", kind: .choice(key: DSPKey.convolverMode, options: convolverModes))
        ]),
        DSPEffect(id: DSPKey.ddc, key: DSPKey.ddc, title: "ViPER DDC", subtitle: "Apply headphone correction profiles", symbol: "headphones", tint: Color(red: 0.08, green: 0.72, blue: 0.65), controls: [
            DSPControl(title: "Correction file", kind: .page(detail: "Choose a DDC profile", destination: .ddc))
        ]),
        DSPEffect(id: DSPKey.liveprog, key: DSPKey.liveprog, title: "Liveprog", subtitle: "Run custom EEL audio scripts", symbol: "chevron.left.forwardslash.chevron.right", tint: Color(red: 0.68, green: 0.34, blue: 0.95), controls: [
            DSPControl(title: "Audio script", kind: .page(detail: "Choose a Liveprog script", destination: .liveprog))
        ]),
        DSPEffect(id: DSPKey.reverb, key: DSPKey.reverb, title: "Reverb", subtitle: "Place the sound in a simulated space", symbol: "building.2", tint: Color(red: 0.30, green: 0.46, blue: 0.98), controls: [
            DSPControl(title: "Room", kind: .choice(key: DSPKey.reverbPreset, options: reverbPresets)),
            DSPControl(title: "Wet amount", kind: .slider(key: DSPKey.reverbAmount, unit: "%", multiplier: 1))
        ]),
        DSPEffect(id: DSPKey.stereo, key: DSPKey.stereo, title: "Stereo widening", subtitle: "Adjust the width of the stereo image", symbol: "arrow.left.and.right", tint: Color(red: 0.02, green: 0.72, blue: 0.83), controls: [
            DSPControl(title: "Width", kind: .slider(key: DSPKey.stereoLevel, unit: "%", multiplier: 2))
        ]),
        DSPEffect(id: DSPKey.eightD, key: DSPKey.eightD, title: "8D audio", subtitle: "Move the stereo image around your head", symbol: "arrow.triangle.2.circlepath", tint: Color(red: 0.94, green: 0.28, blue: 0.61), controls: [
            DSPControl(title: "Rotation speed", kind: .slider(key: DSPKey.eightDSpeed, unit: " Hz", multiplier: 1)),
            DSPControl(title: "Spatial depth", kind: .slider(key: DSPKey.eightDDepth, unit: "%", multiplier: 100)),
            DSPControl(title: "Motion pattern", kind: .choice(key: DSPKey.eightDPattern, options: ["Circular orbit", "Pendulum sweep", "Wide stage"]))
        ]),
        DSPEffect(id: DSPKey.crossfeed, key: DSPKey.crossfeed, title: "Crossfeed", subtitle: "A more natural headphone stereo image", symbol: "ear", tint: Color(red: 0.39, green: 0.40, blue: 0.94), controls: [
            DSPControl(title: "Preset", kind: .choice(key: DSPKey.crossfeedMode, options: crossfeedModes))
        ]),
        DSPEffect(id: DSPKey.tube, key: DSPKey.tube, title: "Analog modelling", subtitle: "Add tube amplifier warmth", symbol: "flame", tint: Color(red: 0.97, green: 0.43, blue: 0.08), controls: [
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
            VStack(alignment: .leading, spacing: 18) {
                header
                masterCard
                HStack {
                    Text("SOUND PROCESSING")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(1.5)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(effects.filter { $0.key != nil && SGDSPSwitch($0.key!) }.count) ACTIVE")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1)
                        .foregroundStyle(Color(uiColor: SGAccentMark()))
                }
                ForEach(effects) { effect in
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
                }
                Button {
                    showResetConfirmation = true
                } label: {
                    Label("Reset all effects", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(uiColor: SGRed()))
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color(uiColor: SGCardBackground()), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                }
                .buttonStyle(.plain)
                credits
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TAURUS 2 / AUDIO")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(2.2)
                .foregroundStyle(Color(uiColor: SGAccentMark()))
            Text("Audio Studio")
                .font(.system(size: 31, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
            Text("Shape your sound. Every adjustment applies as you make it.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }

    private var masterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color(uiColor: SGGreen()))
                    .frame(width: 46, height: 46)
                    .background(Color(uiColor: SGGreen()).opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Audio processing")
                        .font(.system(size: 16, weight: .bold))
                    Text(status)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Toggle("Audio processing", isOn: Binding(
                    get: { masterOn },
                    set: { value in
                        masterOn = value
                        SGDSPSetSwitch(DSPKey.master, value)
                        refresh()
                    }
                ))
                .labelsHidden()
                .tint(Color(uiColor: SGGreen()))
            }
            HStack(spacing: 6) {
                Circle().fill(masterOn ? Color.green : Color.gray).frame(width: 6, height: 6)
                Text(masterOn ? "ENGINE ENABLED" : "ENGINE BYPASSED")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    present(SGDSPPresetsPage())
                } label: {
                    Label("Presets", systemImage: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(uiColor: SGAccentMark()))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(CoreAnimationCardSurface(tint: Color(uiColor: SGGreen()), active: masterOn, reduceMotion: reduceMotion))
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
    @Environment(\.accessibilityReduceMotion) private var environmentReduceMotion
    let effect: DSPEffect
    let enabled: Bool
    @Binding var expanded: Bool
    let reduceMotion: Bool
    let onToggle: (Bool) -> Void
    let onOpenPage: (DSPDestination) -> Void
    let onChanged: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: effect.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(effect.tint)
                    .frame(width: 44, height: 44)
                    .background(effect.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(effect.title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(effect.subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if let _ = effect.key {
                    Toggle(effect.title, isOn: Binding(get: { enabled }, set: onToggle))
                        .labelsHidden()
                        .tint(effect.tint)
                        .scaleEffect(0.88)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(effect.tint)
                }
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                        expanded.toggle()
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .frame(width: 26, height: 36)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)

            if expanded {
                Rectangle().fill(effect.tint.opacity(0.22)).frame(height: 1).padding(.horizontal, 14)
                VStack(spacing: 0) {
                    ForEach(effect.controls) { control in
                        DSPControlView(control: control, tint: effect.tint, onOpenPage: onOpenPage, onChanged: onChanged)
                        if control.id != effect.controls.last?.id {
                            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).padding(.leading, 14)
                        }
                    }
                    if let key = effect.key,
                       [DSPKey.graphicEQ, DSPKey.convolver, DSPKey.ddc, DSPKey.liveprog].contains(key),
                       let error = SGDSPError(key), !error.isEmpty {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text("Not applied · \(error)")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color(uiColor: SGRed()))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 9)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(CoreAnimationCardSurface(tint: effect.tint, active: enabled, reduceMotion: reduceMotion))
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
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
        case let .page(detail, destination):
            Button { onOpenPage(destination) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(control.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary)
                        Text(pageDetail(destination, fallback: detail)).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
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


private func pageDetail(_ destination: DSPDestination, fallback: String) -> String {
    switch destination {
    case .graphicEQ:
        let source = SGDSPString("spotifyglass.dsp.geq.nodes") ?? ""
        let count = source.components(separatedBy: ";").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        return count > 1 ? "\(count) response points" : fallback
    case .impulseResponse:
        return SGDSPChosenFile(SGDSPFileKind(rawValue: 0)!) ?? fallback
    case .ddc:
        return SGDSPChosenFile(SGDSPFileKind(rawValue: 1)!) ?? fallback
    case .liveprog:
        return SGDSPChosenFile(SGDSPFileKind(rawValue: 2)!) ?? fallback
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

private struct CoreAnimationCardSurface: UIViewRepresentable {
    let tint: Color
    let active: Bool
    let reduceMotion: Bool

    func makeUIView(context: Context) -> CardSurfaceView {
        let view = CardSurfaceView()
        view.isUserInteractionEnabled = false
        view.update(tint: UIColor(tint), active: active, reduceMotion: reduceMotion)
        return view
    }

    func updateUIView(_ view: CardSurfaceView, context: Context) {
        view.update(tint: UIColor(tint), active: active, reduceMotion: reduceMotion)
    }
}

private final class CardSurfaceView: UIView {
    private let edge = CAGradientLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = SGCardBackground()
        layer.cornerRadius = 19
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.10).cgColor
        layer.shadowRadius = 16
        layer.shadowOffset = CGSize(width: 0, height: 5)
        edge.startPoint = CGPoint(x: 0, y: 0)
        edge.endPoint = CGPoint(x: 1, y: 1)
        edge.locations = [0, 0.5, 1]
        edge.cornerRadius = 19
        layer.addSublayer(edge)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        edge.frame = bounds
        edge.cornerRadius = layer.cornerRadius
    }

    func update(tint: UIColor, active: Bool, reduceMotion: Bool) {
        backgroundColor = SGCardBackground()
        let alpha: CGFloat = active ? 0.32 : 0.12
        edge.colors = [
            tint.withAlphaComponent(alpha).cgColor,
            UIColor.clear.cgColor,
            tint.withAlphaComponent(alpha * 0.7).cgColor
        ]
        layer.borderColor = tint.withAlphaComponent(active ? 0.52 : 0.18).cgColor
        layer.shadowColor = tint.cgColor
        layer.shadowOpacity = active ? 0.20 : 0.04
        if reduceMotion || !active {
            layer.removeAnimation(forKey: "taurus.edge.pulse")
            edge.removeAnimation(forKey: "taurus.edge.shift")
            return
        }
        if layer.animation(forKey: "taurus.edge.pulse") == nil {
            let pulse = CABasicAnimation(keyPath: "shadowOpacity")
            pulse.fromValue = 0.10
            pulse.toValue = 0.30
            pulse.duration = 2.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            layer.add(pulse, forKey: "taurus.edge.pulse")
            let shift = CABasicAnimation(keyPath: "opacity")
            shift.fromValue = 0.55
            shift.toValue = 1
            shift.duration = 3.2
            shift.autoreverses = true
            shift.repeatCount = .infinity
            edge.add(shift, forKey: "taurus.edge.shift")
        }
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
