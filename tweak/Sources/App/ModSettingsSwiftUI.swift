import UIKit
import Combine
import SwiftUI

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
        host.view.backgroundColor = SGCustomBackgroundIsEnabled() ? .clear : Color.black.description == "" ? .black : .black
        host.view.overrideUserInterfaceStyle = .dark
        return host
    }
}

private struct SGTaurusSectionDisplay: Identifiable {
    let id: Int
    let section: SGModSection
    let rows: [(index: Int, row: SGModRow)]
}

private struct SGTaurusSettingsRoot: View {
    let sections: [SGModSection]
    let owner: UIViewController
    let hero: UIView
    @State private var search = ""
    @State private var selectedSectionID: Int? = nil
    @State private var revision = 0
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showingAlert = false

    private var accent: Color { Color(uiColor: SGGreen()) }
    private var canvas: Color { SGCustomBackgroundIsEnabled() ? .clear : Color(red: 0.012, green: 0.014, blue: 0.020) }
    private var railFill: Color { Color(white: 0.055) }
    private var hairline: Color { Color.white.opacity(0.09) }

    private var refreshNotifications: [Notification.Name] {
        var names = Set<Notification.Name>()
        for section in sections {
            for row in section.rows ?? [] {
                if let name = row.refreshOn {
                    names.insert(name)
                }
            }
        }
        return Array(names)
    }

    private var totalRowCount: Int {
        sections.reduce(0) { $0 + ($1.rows?.count ?? 0) }
    }

    private var activeOverrideCount: Int {
        var count = 0
        for section in sections {
            for row in section.rows ?? [] {
                if let key = row.key, !key.isEmpty, rowIsOn(row, key: key) {
                    count += 1
                }
            }
        }
        return count
    }

    private var visibleSections: [SGTaurusSectionDisplay] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return sections.enumerated().compactMap { index, section in
            if query.isEmpty, let selected = selectedSectionID, selected != index {
                return nil
            }
            let sectionTitle = section.title ?? ""
            let sectionMatches = !query.isEmpty && sectionTitle.localizedCaseInsensitiveContains(query)
            let rows: [(index: Int, row: SGModRow)] = (section.rows ?? []).enumerated().compactMap { rowIndex, row in
                let visible = row.visible == nil || row.visible?() == true
                guard visible else { return nil }
                if query.isEmpty || sectionMatches {
                    return (index: rowIndex, row: row)
                }
                let matches = (row.title ?? "").localizedCaseInsensitiveContains(query) ||
                    (row.subtitle ?? "").localizedCaseInsensitiveContains(query) ||
                    (row.key ?? "").localizedCaseInsensitiveContains(query)
                return matches ? (index: rowIndex, row: row) : nil
            }
            return rows.isEmpty ? nil : SGTaurusSectionDisplay(id: index, section: section, rows: rows)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                consoleHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                signalStrip
                    .padding(.horizontal, 16)

                commandSearchBar
                    .padding(.horizontal, 16)

                if sections.count > 1 {
                    sectionJumpRail
                }

                ForEach(visibleSections) { item in
                    let section = item.section
                    let rows = item.rows
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Rectangle()
                                .fill(accent.opacity(0.85))
                                .frame(width: 2, height: 11)
                            if let title = section.title, !title.isEmpty {
                                Text(title.uppercased())
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(rows.count)")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)

                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.index) { pos, entry in
                                let row = entry.row
                                settingsRow(row)
                                if pos != rows.count - 1 {
                                    Rectangle()
                                        .fill(hairline)
                                        .frame(height: 0.66)
                                        .padding(.leading, row.symbol == nil ? 16 : 56)
                                }
                            }
                        }
                        .background(railFill)
                        .overlay(
                            Rectangle()
                                .stroke(hairline, lineWidth: 0.66)
                        )
                        .padding(.horizontal, 16)

                        if let footer = section.footer, !footer.isEmpty {
                            Text(footer)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Rectangle().fill(accent).frame(width: 6, height: 6)
                    Text("TAURUS CONSOLE")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .accessibilityIdentifier("taurus.settings")
        .background(canvas.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 76) }
        .preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            revision += 1
        }
        .onReceive(Publishers.MergeMany(refreshNotifications.map { NotificationCenter.default.publisher(for: $0) })) { _ in
            revision += 1
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("OK", role: .cancel) {}
            if alertTitle.contains("unstable") {
                Button("Open GitHub") { SGOpenURL(SGRepoURL) }
            }
        } message: { Text(alertMessage) }
    }

    private var consoleHeader: some View {
        ZStack(alignment: .bottomLeading) {
            SGTaurusHero(view: hero)
                .frame(height: 176)
                .clipped()

            LinearGradient(
                colors: [
                    Color.black.opacity(0.08),
                    Color.black.opacity(0.55),
                    Color.black.opacity(0.92)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SYS // SETTINGS")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(accent)
                    Text("Taurus")
                        .font(.system(size: 26, weight: .semibold, design: .default))
                        .foregroundStyle(.white)
                }
                Spacer()
                Text("2-CH DSP")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.78))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.65))
                    .overlay(Rectangle().stroke(hairline, lineWidth: 0.66))
            }
            .padding(14)
        }
        .overlay(Rectangle().stroke(hairline, lineWidth: 0.8))
    }

    private var signalStrip: some View {
        HStack(spacing: 0) {
            signalCell(label: "ACTIVE", value: "\(activeOverrideCount)")
            Rectangle().fill(hairline).frame(width: 0.66)
            signalCell(label: "MODULES", value: "\(totalRowCount)")
            Rectangle().fill(hairline).frame(width: 0.66)
            signalCell(label: "BACKDROP", value: SGCustomBackgroundIsEnabled() ? "GLASS" : "AMOLED")
        }
        .frame(height: 44)
        .background(railFill)
        .overlay(Rectangle().stroke(hairline, lineWidth: 0.66))
    }

    private func signalCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced).monospacedDigit())
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
    }

    private var commandSearchBar: some View {
        HStack(spacing: 10) {
            Text(">")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
            TextField("Filter keys, titles, or modules", text: $search)
                .font(.system(size: 13.5, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !search.isEmpty {
                Button { search = "" } label: {
                    Text("CLR")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(railFill)
        .overlay(Rectangle().stroke(search.isEmpty ? hairline : accent.opacity(0.65), lineWidth: 0.66))
    }

    private var sectionJumpRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                jumpChip(title: "ALL", isSelected: selectedSectionID == nil) {
                    selectedSectionID = nil
                }
                ForEach(sections.indices, id: \.self) { idx in
                    let raw = sections[idx].title ?? "SEC \(idx + 1)"
                    let shortTitle = raw.split(separator: " ").first.map(String.init)?.uppercased() ?? "SEC"
                    jumpChip(title: shortTitle, isSelected: selectedSectionID == idx) {
                        selectedSectionID = selectedSectionID == idx ? nil : idx
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func jumpChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(0.6)
                .foregroundStyle(isSelected ? Color.black : Color.white.opacity(0.75))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isSelected ? accent : railFill)
                .overlay(Rectangle().stroke(isSelected ? accent : hairline, lineWidth: 0.66))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func settingsRow(_ row: SGModRow) -> some View {
        if row.number != nil {
            let waitKey = row.waitsOn ?? ""
            let waiting = !waitKey.isEmpty && !SGFlag(waitKey, false)
            let minVal = row.minimum
            let maxVal = max(minVal, row.maximum)
            let stepVal = row.step > 0 ? row.step : 0.01
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(row.title ?? "").font(.system(size: 14, weight: .medium))
                    Spacer()
                    Text(row.format?(row.number?() ?? 0) ?? "")
                        .font(.system(size: 11.5, design: .monospaced).monospacedDigit())
                        .foregroundStyle(accent)
                }
                if let subtitle = row.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Slider(value: Binding(
                    get: { min(maxVal, max(minVal, row.number?() ?? minVal)) },
                    set: { value in
                        let snapped = row.step > 0 ? minVal + ((value - minVal) / stepVal).rounded() * stepVal : value
                        row.setNumber?(min(maxVal, max(minVal, snapped)))
                        revision += 1
                    }
                ), in: minVal...maxVal, step: stepVal)
                .tint(accent)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .opacity(waiting ? 0.38 : 1)
            .disabled(waiting)
        } else {
            let waitKey = row.waitsOn ?? ""
            let waiting = !waitKey.isEmpty && !SGFlag(waitKey, false)
            let isOn: Bool = {
                guard let key = row.key, !key.isEmpty else { return false }
                return rowIsOn(row, key: key)
            }()
            HStack(spacing: 12) {
                if let image = row.image {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 28, height: 28)
                } else if let symbol = row.symbol, !symbol.isEmpty {
                    Image(systemName: symbol).font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color(uiColor: row.color ?? SGGreen()))
                        .frame(width: 24, height: 24)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(row.title ?? "")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(row.color.map { Color(uiColor: $0) } ?? .white)
                        if let key = row.key, !key.isEmpty, isOn {
                            Rectangle()
                                .fill(accent)
                                .frame(width: 5, height: 5)
                        }
                    }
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
                    .labelsHidden().toggleStyle(.switch).tint(accent).disabled(isLocked(row, key: key) || waiting)
                    if let info = row.info, !info.isEmpty {
                        Button { presentAlert(row.title ?? "About", info) } label: {
                            Image(systemName: "info.circle").foregroundStyle(.secondary).font(.system(size: 16))
                        }.buttonStyle(.plain).padding(.leading, 2)
                    }
                } else {
                    if let value = row.value?(), !value.isEmpty {
                        Text(value).font(.system(size: 11.5, weight: .medium, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if row.page != nil || row.action != nil {
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .opacity(waiting ? 0.38 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !waiting else { return }
                if let key = row.key, isLocked(row, key: key) {
                    presentLockedAlert(row, key: key)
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

    private func presentLockedAlert(_ row: SGModRow, key: String) {
        let label = row.title ?? key
        presentAlert("Overridden by another setting", "\(label) is locked by flag \"\(key)\". Check All flags to see which forced rule is active.")
    }

    private func setRow(_ row: SGModRow, key: String, on: Bool) {
        if isLocked(row, key: key) {
            presentLockedAlert(row, key: key)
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
