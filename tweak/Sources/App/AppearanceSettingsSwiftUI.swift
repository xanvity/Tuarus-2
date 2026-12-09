import SwiftUI
import UIKit

@objc(SGAppearanceSettingsSwiftUIFactory)
public final class SGAppearanceSettingsSwiftUIFactory: NSObject {
    @objc(makePageWithSections:owner:title:intro:footer:)
    public static func makePage(
        sections: [SGModSection],
        owner: UIViewController,
        title: String,
        intro: String?,
        footer: String?
    ) -> UIViewController {
        let host = UIHostingController(rootView: SGAppearanceRoot(
            sections: sections, owner: owner, intro: intro, footer: footer
        ))
        host.title = title
        host.navigationItem.largeTitleDisplayMode = .never
        host.view.backgroundColor = SGCustomBackgroundIsEnabled() ? .clear : SGPageBackground()
        host.view.overrideUserInterfaceStyle = .dark
        return host
    }
}

private struct SGAppearanceSectionDisplay: Identifiable {
    let id: Int
    let section: SGModSection
    let rows: [SGModRow]
}

private struct SGAppearanceRoot: View {
    let sections: [SGModSection]
    let owner: UIViewController
    let intro: String?
    let footer: String?

    @State private var revision = 0
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showingAlert = false

    private var accent: Color { Color(uiColor: SGGreen()) }
    private var background: Color { Color(uiColor: SGCustomBackgroundIsEnabled() ? .clear : SGPageBackground()) }
    private var card: Color { Color(uiColor: SGCardBackground()) }

    private var visibleSections: [SGAppearanceSectionDisplay] {
        sections.enumerated().compactMap { index, section in
            let rows = (section.rows ?? []).filter { $0.visible == nil || $0.visible?() == true }
            return rows.isEmpty ? nil : SGAppearanceSectionDisplay(id: index, section: section, rows: rows)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                if let intro, !intro.isEmpty {
                    note(intro).padding(.horizontal, 16).padding(.top, 12)
                } else {
                    Color.clear.frame(height: 4)
                }

                ForEach(visibleSections) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        if let heading = item.section.title, !heading.isEmpty {
                            Text(heading.uppercased())
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .tracking(1.1)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 7)
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(item.rows.enumerated()), id: \.offset) { index, row in
                                appearanceRow(row)
                                if index < item.rows.count - 1 {
                                    Rectangle().fill(.white.opacity(0.07))
                                        .frame(height: 1)
                                        .padding(.leading, row.symbol == nil ? 15 : 58)
                                }
                            }
                        }
                        .background(card, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .stroke(LinearGradient(
                                    colors: [accent.opacity(0.25), .white.opacity(0.07), accent.opacity(0.12)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                ), lineWidth: 1)
                        }
                        if let sectionFooter = item.section.footer, !sectionFooter.isEmpty {
                            note(sectionFooter).padding(.horizontal, 7)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                if let footer, !footer.isEmpty {
                    note(footer).padding(.horizontal, 22)
                }
                Color.clear.frame(height: 28)
            }
        }
        .background(background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 76) }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("taurus.appearance.\(revision)")
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 700_000_000)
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

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func appearanceRow(_ row: SGModRow) -> some View {
        if row.number != nil {
            sliderRow(row)
        } else {
            let key = row.key ?? ""
            let waitKey = row.waitsOn ?? ""
            let waiting = !waitKey.isEmpty && !SGFlag(waitKey, false)
            HStack(spacing: 12) {
                leadingIcon(row)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title ?? "")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(row.color.map { Color(uiColor: $0) } ?? .white)
                    if let subtitle = row.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                if !key.isEmpty {
                    Toggle(row.title ?? "Setting", isOn: Binding(
                        get: { isOn(row, key: key) },
                        set: { set(row, key: key, on: $0) }
                    ))
                    .labelsHidden()
                    .tint(accent)
                    .scaleEffect(0.94)
                    .disabled(waiting || isLocked(row, key: key))
                } else {
                    if let value = row.value?(), !value.isEmpty {
                        Text(value)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if row.page != nil || row.action != nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                if let info = row.info, !info.isEmpty {
                    Button { showAlert(row.title ?? "About", info) } label: {
                        Image(systemName: "info.circle").font(.system(size: 17)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .opacity(waiting ? 0.4 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !waiting, key.isEmpty else { return }
                activate(row)
            }
        }
    }

    @ViewBuilder private func leadingIcon(_ row: SGModRow) -> some View {
        if let image = row.image {
            Image(uiImage: image).resizable().scaledToFit().frame(width: 30, height: 30)
        } else if let symbol = row.symbol, !symbol.isEmpty {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color(uiColor: row.color ?? SGGreen()).opacity(0.17))
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(uiColor: row.color ?? SGGreen()))
            }
            .frame(width: 32, height: 32)
        }
    }

    private func sliderRow(_ row: SGModRow) -> some View {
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
                    let step = row.step
                    let snapped = step > 0 ? row.minimum + ((value - row.minimum) / step).rounded() * step : value
                    row.setNumber?(min(row.maximum, max(row.minimum, snapped)))
                    revision += 1
                }
            ), in: row.minimum...max(row.minimum, row.maximum), step: row.step > 0 ? row.step : 0.01)
            .tint(accent)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
    }

    private func isOn(_ row: SGModRow, key: String) -> Bool {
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

    private func set(_ row: SGModRow, key: String, on: Bool) {
        guard !isLocked(row, key: key) else {
            showAlert("Overridden by another setting", "Another switch is forcing this flag, so this row cannot change it.")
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

    private func showAlert(_ title: String, _ message: String) {
        alertTitle = title
        alertMessage = message
        showingAlert = true
    }
}
