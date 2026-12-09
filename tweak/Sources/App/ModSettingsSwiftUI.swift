import SwiftUI
import UIKit

private struct SGTaurusHero: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

@objc(SGTaurusSettingsSwiftUIFactory)
public final class SGTaurusSettingsSwiftUIFactory: NSObject {
    @objc(makeControllerWithSections:owner:hero:)
    public static func makeController(sections: [SGModSection], owner: UIViewController, hero: UIView) -> UIViewController {
        let root = SGTaurusSettingsRoot(sections: sections, owner: owner, hero: hero)
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = SGCustomBackgroundIsEnabled() ? .clear : SGPageBackground()
        host.view.overrideUserInterfaceStyle = .dark
        return host
    }
}

private struct SGTaurusToggleStyle: ToggleStyle {
    let accent: Color
    let reduceMotion: Bool
    let label: String

    func makeBody(configuration: Configuration) -> some View {
        Button {
            if reduceMotion {
                configuration.isOn.toggle()
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                    configuration.isOn.toggle()
                }
            }
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? accent.opacity(0.24) : Color.white.opacity(0.10))
                Capsule().stroke(configuration.isOn ? accent.opacity(0.75) : Color.white.opacity(0.16), lineWidth: 1)
                Circle().fill(configuration.isOn ? accent : Color.white.opacity(0.58))
                    .frame(width: 20, height: 20)
                    .padding(3)
                    .shadow(color: configuration.isOn && !reduceMotion ? accent.opacity(0.55) : .clear, radius: 7)
            }
            .frame(width: 49, height: 27)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

private struct SGTaurusSectionDisplay: Identifiable {
    let id: Int
    let section: SGModSection
    let rows: [SGModRow]
}

private struct SGTaurusSettingsRoot: View {
    let sections: [SGModSection]
    let owner: UIViewController
    let hero: UIView
    @State private var search = ""
    @State private var revision = 0
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showingAlert = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { Color(uiColor: SGGreen()) }
    private var background: Color { Color(uiColor: SGCustomBackgroundIsEnabled() ? .clear : SGPageBackground()) }
    private var card: Color { Color(uiColor: SGCardBackground()) }

    private var visibleSections: [SGTaurusSectionDisplay] {
        sections.enumerated().compactMap { index, section in
            let rows = (section.rows ?? []).filter { row in
                let visible = row.visible == nil || row.visible?() == true
                let matches = search.isEmpty || (row.title ?? "").localizedCaseInsensitiveContains(search) ||
                    (row.subtitle ?? "").localizedCaseInsensitiveContains(search)
                return visible && matches
            }
            return rows.isEmpty ? nil : SGTaurusSectionDisplay(id: index, section: section, rows: rows)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 22) {
                SGTaurusHero(view: hero)
                    .frame(height: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search Taurus settings", text: $search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.07), lineWidth: 1))
                .padding(.horizontal, 16)

                ForEach(visibleSections) { item in
                    let section = item.section
                    let rows = item.rows
                    VStack(alignment: .leading, spacing: 9) {
                        if let title = section.title, !title.isEmpty {
                            Text(title.uppercased())
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .tracking(1.25)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 7)
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                settingsRow(row)
                                if index != rows.count - 1 {
                                    Rectangle().fill(.white.opacity(0.065)).frame(height: 1).padding(.leading, row.symbol == nil ? 15 : 58)
                                }
                            }
                        }
                        .background(card, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(LinearGradient(colors: [accent.opacity(0.30), .white.opacity(0.07), accent.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                        if let footer = section.footer, !footer.isEmpty {
                            Text(footer).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 7)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                Text("TAURUS 2  ·  BUILT BY THE CONTRIBUTORS")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .tracking(0.8).foregroundStyle(.tertiary)
                    .padding(.top, 2).padding(.bottom, 32)
            }
        }
        .accessibilityIdentifier("taurus.settings.\(revision)")
        .background(background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 76) }
        .preferredColorScheme(.dark)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                revision += 1
            }
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("OK", role: .cancel) {}
            if alertTitle.contains("unstable") {
                Button("Open GitHub") { SGOpenURL(SGRepoURL) }
            }
        } message: { Text(alertMessage) }
    }

    @ViewBuilder private func settingsRow(_ row: SGModRow) -> some View {
        if row.number != nil {
            let waitKey = row.waitsOn ?? ""
            let waiting = !waitKey.isEmpty && !SGFlag(waitKey, false)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(row.title ?? "").font(.system(size: 14, weight: .medium))
                    Spacer()
                    Text(row.format?(row.number?() ?? 0) ?? "")
                        .font(.system(size: 12, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let subtitle = row.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Slider(value: Binding(
                    get: { row.number?() ?? row.minimum },
                    set: { value in
                        let snapped = row.step > 0 ? row.minimum + ((value - row.minimum) / row.step).rounded() * row.step : value
                        row.setNumber?(min(row.maximum, max(row.minimum, snapped)))
                        revision += 1
                    }
                ), in: row.minimum...max(row.minimum, row.maximum), step: row.step > 0 ? row.step : 0.01)
                .tint(accent)
            }
            .padding(.horizontal, 15).padding(.vertical, 13)
            .opacity(waiting ? 0.38 : 1)
            .disabled(waiting)
        } else {
            let waitKey = row.waitsOn ?? ""
            let waiting = !waitKey.isEmpty && !SGFlag(waitKey, false)
            HStack(spacing: 12) {
                if let image = row.image {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 30, height: 30)
                } else if let symbol = row.symbol, !symbol.isEmpty {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9).fill(Color(uiColor: row.color ?? SGGreen()).opacity(0.17))
                        Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(uiColor: row.color ?? SGGreen()))
                    }.frame(width: 32, height: 32)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title ?? "")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(row.color.map { Color(uiColor: $0) } ?? .white)
                    if let subtitle = row.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let progress = row.progress, progress() >= 0 {
                        ProgressView(value: min(1, progress())).tint(accent).padding(.top, 4)
                    }
                }
                Spacer(minLength: 4)
                if let key = row.key, !key.isEmpty {
                    Toggle(row.title ?? "Setting", isOn: Binding(
                        get: { rowIsOn(row, key: key) },
                        set: { setRow(row, key: key, on: $0) }
                    ))
                    .labelsHidden().toggleStyle(SGTaurusToggleStyle(accent: accent, reduceMotion: reduceMotion, label: row.title ?? "Setting")).disabled(isLocked(row, key: key) || waiting)
                    if let info = row.info, !info.isEmpty {
                        Button { presentAlert(row.title ?? "About", info) } label: {
                            Image(systemName: "info.circle").foregroundStyle(.secondary).font(.system(size: 17))
                        }.padding(.leading, 2)
                    }
                } else {
                    if let value = row.value?(), !value.isEmpty {
                        Text(value).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if row.page != nil || row.action != nil {
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 15).padding(.vertical, 13)
            .opacity(waiting ? 0.38 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !waiting else { return }
                if let key = row.key, isLocked(row, key: key) {
                    presentAlert("Overridden by another setting", "Another switch is forcing this flag, so this row cannot change it.")
                    return
                }
                guard row.key == nil else { return }
                activate(row)
            }
        }
    }

    private func rowIsOn(_ row: SGModRow, key: String) -> Bool {
        if row.flag {
            if let locked = SGLockedFlagValue(key, nil) as? NSNumber { return locked.boolValue != row.forceOff }
            if let override = SGFlagOverride(key) as? NSNumber { return override.boolValue != row.forceOff }
            return false
        }
        return SGFlag(key, row.defaultOn)
    }

    private func isLocked(_ row: SGModRow, key: String) -> Bool {
        row.flag && SGLockedFlagValue(key, nil) != nil
    }

    private func setRow(_ row: SGModRow, key: String, on: Bool) {
        if isLocked(row, key: key) {
            presentAlert("Overridden by another setting", "Another switch is forcing this flag, so this row cannot change it.")
            return
        }
        if row.flag {
            SGSetFlagOverride(key, on ? NSNumber(value: !row.forceOff) : nil)
        } else {
            SGSetEnabled(key, on)
        }
        row.changed?(on)
        revision += 1
        if on, let warning = row.warning, !warning.isEmpty {
            alertTitle = (row.title ?? "Setting") + " is unstable"
            alertMessage = warning
            showingAlert = true
        }
    }

    private func activate(_ row: SGModRow) {
        if let page = row.page?() {
            owner.navigationController?.pushViewController(page, animated: true)
            return
        }
        row.action?()
        revision += 1
    }

    private func presentAlert(_ title: String, _ message: String) {
        alertTitle = title
        alertMessage = message
        showingAlert = true
    }
}
