import SwiftUI
import UIKit

@objc(SGAutoMixSettingsSwiftUIFactory)
public final class SGAutoMixSettingsSwiftUIFactory: NSObject {
    @objc public static func makePage() -> UIViewController {
        let controller = UIHostingController(rootView: MixStudioRootView())
        controller.title = "Mix Studio"
        controller.navigationItem.largeTitleDisplayMode = .never
        controller.view.backgroundColor = SGCustomBackgroundIsEnabled() ? .clear : SGPageBackground()
        controller.view.overrideUserInterfaceStyle = .dark
        return controller
    }
}

private struct MixStudioRootView: View {
    @State private var revision = 0
    @State private var masterOn = SGFlag(SGKeyAutoMix, true)
    @State private var style = Int(SGInt(SGKeyAutoMixStyle, 0))
    @State private var duration = Double(SGAutoMixBlendSeconds())
    @State private var beats32 = SGAutoMix32BeatsEnabled()
    @State private var showingRestart = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showingAlert = false

    private let accent = Color(uiColor: SGGreen())
    private let sources: [(String, String, String)] = [
        ("Playlists", "music.note.list", SGKeyAutoMixPlaylists),
        ("Albums", "square.stack", SGKeyAutoMixAlbums),
        ("Liked Songs", "heart.fill", SGKeyAutoMixLikedSongs),
        ("Artists and radio", "dot.radiowaves.left.and.right", SGKeyAutoMixRadio),
        ("Queued songs", "text.line.first.and.arrowtriangle.forward", SGKeyAutoMixQueue),
        ("Autoplay", "infinity", SGKeyAutoMixAutoplay),
        ("Smart Shuffle · avoid repeats", "shuffle", SGKeyAutoMixAvoidRepeats)
    ]

    private var status: String { SGAutoMixStatus() ?? "Waiting for Spotify's player" }
    private var lastTransition: String { SGAutoMixLastTransition() ?? "No track change recorded this launch" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                engineCard
                sourcesCard
                auditionCard
                statusCard
                footer
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 30)
        }
        .background(Color(uiColor: SGCustomBackgroundIsEnabled() ? .clear : SGPageBackground()).ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 76) }
        .preferredColorScheme(.dark)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 800_000_000)
                revision &+= 1
            }
        }
        .confirmationDialog("Restart Spotify?", isPresented: $showingRestart, titleVisibility: .visible) {
            Button("Accept & Restart", role: .destructive) { SGRestartSpotify() }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("Taurus AutoMix needs one restart to load its playback hooks and disable Spotify's native AutoMix engine.")
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("OK", role: .cancel) {}
        } message: { Text(alertMessage) }
    }

    private var hero: some View {
        HStack(spacing: 13) {
            ZStack {
                Image(systemName: "waveform.path")
                    .font(.system(size: 25, weight: .regular))
                    .foregroundStyle(accent)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text("AutoMix")
                    .font(.system(size: 25, weight: .semibold))
                Text("Shape the handoff between tracks.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Circle().fill(masterOn ? accent : Color.gray).frame(width: 8, height: 8)
        }
        .padding(16)
        .background(cardSurface())
    }

    private var engineCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            sectionHeading("MIX ENGINE", symbol: "slider.horizontal.3")
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Taurus AutoMix").font(.system(size: 15, weight: .bold))
                    Text(masterOn ? "Taurus controls eligible transitions" : "Spotify playback is left untouched")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Taurus AutoMix", isOn: Binding(get: { masterOn }, set: setMaster))
                    .labelsHidden().tint(accent)
            }
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Transition engine").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(style == 0 ? "SMART BLEND" : "CLEAN CROSSFADE")
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .tracking(0.7).foregroundStyle(accent)
                }
                Picker("Transition engine", selection: Binding(
                    get: { style },
                    set: { style = $0; SGSetInt(SGKeyAutoMixStyle, $0); SGAutoMixSettingsChanged(); revision &+= 1 }
                )) {
                    Text("Smart blend").tag(0)
                    Text("Clean crossfade").tag(1)
                }
                .pickerStyle(.segmented).tint(accent).disabled(!masterOn)
                Text(style == 0
                     ? "Uses Taurus timing when Spotify provides transition metadata, then falls back to your duration."
                     : "Uses your chosen fallback duration consistently.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Fallback transition").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("\(Int(duration)) sec")
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                }
                Slider(value: Binding(
                    get: { duration },
                    set: { duration = $0; SGSetInt(SGKeyAutoMixLength, Int($0.rounded())); SGAutoMixSettingsChanged(); revision &+= 1 }
                ), in: 1...12, step: 1).tint(accent).disabled(!masterOn)
                HStack {
                    Text("1 SEC"); Spacer(); Text("12 SEC")
                }.font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(.tertiary)
                Text("Used when a native Spotify transition is unavailable.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("32-beat Automix").font(.system(size: 13, weight: .semibold))
                        Text("Prefer 32-beat phrasing for transitions when available")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("32-beat Automix", isOn: Binding(
                        get: { beats32 },
                        set: { beats32 = $0; SGSetEnabled(SGKeyAutoMix32Beats, $0); SGAutoMixSettingsChanged(); revision &+= 1 }
                    ))
                    .labelsHidden().tint(accent).disabled(!masterOn)
                }
                actionButton("Save current mix", detail: SGAutoMixSavedMixSummary(), symbol: "bookmark.fill") {
                    SGAutoMixSaveCurrentMix()
                    revision &+= 1
                    show("Mix saved", SGAutoMixSavedMixSummary())
                }
            }
        }
        .padding(16)
        .background(cardSurface())
    }

    private var sourcesCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeading("PLAYBACK SOURCES", symbol: "point.3.connected.trianglepath.dotted")
                .padding(.bottom, 7)
            ForEach(Array(sources.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 11) {
                    Image(systemName: item.1).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent).frame(width: 28)
                    Text(item.0).font(.system(size: 13, weight: .medium))
                    Spacer()
                    Toggle(item.0, isOn: Binding(
                        get: { SGFlag(item.2, true) },
                        set: { SGSetEnabled(item.2, $0); SGAutoMixSettingsChanged(); revision &+= 1 }
                    ))
                    .labelsHidden().tint(accent).scaleEffect(0.88)
                    .disabled(!masterOn && item.2 != SGKeyAutoMixAvoidRepeats)
                }
                .padding(.vertical, 9)
                if index < sources.count - 1 {
                    Rectangle().fill(.white.opacity(0.07)).frame(height: 1).padding(.leading, 39)
                }
            }
            Text("Podcasts, audiobooks, local files and ads remain untouched.")
                .font(.system(size: 10)).foregroundStyle(.secondary).padding(.top, 7)
        }
        .padding(16)
        .background(cardSurface())
    }

    private var auditionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("AUDITION", symbol: "headphones")
            actionButton("Apply to current playlist", detail: "Apply the selected engine and duration", symbol: "checkmark.circle") {
                let applied = SGAutoMixApplyCurrentPlayback()
                show(applied ? "Mix settings applied" : "Mix is waiting",
                     applied ? "Your selected transition engine is active for eligible playback. Spotify's native editor remains responsible for its per-track mix curves." : (SGAutoMixStatus() ?? "Start eligible playback and try again."))
            }
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            actionButton("Audition next transition", detail: "Jump to the final 15 seconds of this track", symbol: "play.circle") {
                let started = SGAutoMixPreviewTransition()
                show(started ? "Transition audition started" : "Can't audition yet",
                     started ? "Listen for the queued track to enter during the ending. For a clear comparison, choose Clean crossfade and a 12-second fallback." : "Start an eligible playlist or album with another track queued. The current track must be longer than 15 seconds.")
            }
        }
        .padding(16)
        .background(cardSurface())
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeading("LIVE STATUS", symbol: "waveform.path.ecg")
            statusLine("Playback status", value: status)
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            statusLine("Last transition", value: lastTransition)
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            actionButton("Transition diagnostics", detail: "Inspect Spotify's transition metadata and playback plan", symbol: "stethoscope") {
                show("Transition diagnostics", SGAutoMixTransitionDetails() ?? "No transition diagnostics are available.")
            }
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            actionButton("Spotify playback configuration", detail: "Inspect crossfade and AutoMix flags received from Spotify", symbol: "doc.text.magnifyingglass") {
                show("Spotify playback configuration", configLines())
            }
        }
        .padding(16)
        .background(cardSurface())
    }

    private var footer: some View {
        Text("Spotify's native AutoMix stays disabled while Taurus AutoMix is on. Changes to playback-source options apply to subsequent playback contexts. Restart Spotify after enabling AutoMix.")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 5)
    }

    private func sectionHeading(_ title: String, symbol: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).foregroundStyle(accent)
            Text(title).tracking(1.0).foregroundStyle(.secondary)
        }.font(.system(size: 11, weight: .semibold))
    }

    private func statusLine(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Text(value).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionButton(_ title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent).frame(width: 27)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func cardSurface() -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(uiColor: SGCardBackground()))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
            }
    }

    private func setMaster(_ value: Bool) {
        masterOn = value
        SGSetEnabled(SGKeyAutoMix, value)
        SGAutoMixSettingsChanged()
        revision &+= 1
        if value { showingRestart = true }
    }

    private func show(_ title: String, _ message: String) {
        alertTitle = title
        alertMessage = message
        showingAlert = true
    }

    private func configLines() -> String {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let url = caches?.appendingPathComponent("spoti.pw/AdBlock", isDirectory: true).appendingPathComponent("live-config.txt")
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else {
            return "No config recorded yet: Spoof Premium off, or nothing fetched this launch."
        }
        let lines = text.components(separatedBy: "\n").filter {
            let lower = $0.lowercased()
            return lower.contains("crossfade") || lower.contains("automix") || lower.contains("gapless")
        }
        return lines.isEmpty ? "The config says nothing about crossfade or automix." : lines.joined(separator: "\n")
    }
}
