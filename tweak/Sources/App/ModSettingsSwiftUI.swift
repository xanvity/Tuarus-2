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
        host.view.backgroundColor = .black
        host.view.overrideUserInterfaceStyle = .dark
        return host
    }
}

private struct SGTaurusThemeSnapshot {
    let presetIndex: Int
    let isChristmas: Bool
    let accentColor: Color
    let secondaryAccent: Color
    let tintColor: Color
    let borderColor: Color
    let label: String

    private static func readHexColor(forKey key: String, defaults: UserDefaults) -> Color? {
        guard let raw = defaults.object(forKey: key) else { return nil }
        let rgb: Int
        if let num = raw as? NSNumber {
            rgb = num.intValue
        } else if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "#", with: "")
                .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            guard let parsed = Int(trimmed, radix: 16) else { return nil }
            rgb = parsed
        } else {
            return nil
        }
        guard rgb >= 0 && rgb <= 0xFFFFFF else { return nil }
        return Color(
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0
        )
    }

    static func current() -> SGTaurusThemeSnapshot {
        let defaults = UserDefaults.standard
        let rawIndex = defaults.object(forKey: "spotifyglass.theme.preset") as? Int ?? 0
        let index = max(0, min(7, rawIndex))
        let isChristmas = index == 3
        let rgbTable: [UInt32] = [
            0x1ED760, // Taurus
            0x8B7CFF, // Midnight Rain
            0x25C7E8, // Ocean Abyss
            0x159B58, // Christmas
            0xFF9B55, // Sunset
            0x1ED760, // Custom
            0xD65CFF, // Cyberpunk
            0x658CFF  // Deep Space
        ]
        let nameTable = [
            "Taurus", "Midnight Rain", "Ocean Abyss", "Christmas",
            "Sunset", "Custom", "Cyberpunk", "Deep Space"
        ]
        let fallbackRGB = rgbTable[0]
        let fallbackColor = Color(
            red: Double((fallbackRGB >> 16) & 255) / 255.0,
            green: Double((fallbackRGB >> 8) & 255) / 255.0,
            blue: Double(fallbackRGB & 255) / 255.0
        )
        let accent: Color
        if index == 5 {
            let key = SGRedesignedUIStored() ? "spotifyglass.redesign.accent" : "spotifyglass.accent"
            accent = readHexColor(forKey: key, defaults: defaults) ?? fallbackColor
        } else {
            let rgb = rgbTable[index]
            accent = Color(
                red: Double((rgb >> 16) & 255) / 255.0,
                green: Double((rgb >> 8) & 255) / 255.0,
                blue: Double(rgb & 255) / 255.0
            )
        }
        let cranberry = Color(red: 0.82, green: 0.18, blue: 0.27)
        let secondaryAccent = isChristmas ? cranberry : accent.opacity(0.75)
        let tintColor = isChristmas ? cranberry.opacity(0.14) : accent.opacity(0.08)
        let borderColor = isChristmas ? cranberry.opacity(0.42) : Color.white.opacity(0.16)
        let label = isChristmas ? "Christmas" : nameTable[index]
        return SGTaurusThemeSnapshot(
            presetIndex: index,
            isChristmas: isChristmas,
            accentColor: accent,
            secondaryAccent: secondaryAccent,
            tintColor: tintColor,
            borderColor: borderColor,
            label: label
        )
    }
}

private struct SGTaurusLiquidGlass: ViewModifier {
    var cornerRadius: CGFloat
    var theme: SGTaurusThemeSnapshot

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if #available(iOS 26.0, *) {
                content
                    .background(theme.tintColor, in: shape)
                    .glassEffect(.clear, in: shape)
                    .overlay(shape.strokeBorder(theme.borderColor, lineWidth: theme.isChristmas ? 0.9 : 0.75))
            } else {
                content
                    .background(theme.tintColor, in: shape)
                    .background(.ultraThinMaterial.opacity(0.45), in: shape)
                    .overlay(shape.strokeBorder(theme.borderColor, lineWidth: theme.isChristmas ? 0.9 : 0.75))
            }
        }
    }
}

private extension View {
    func taurusLiquidGlass(cornerRadius: CGFloat = 16, theme: SGTaurusThemeSnapshot) -> some View {
        modifier(SGTaurusLiquidGlass(cornerRadius: cornerRadius, theme: theme))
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

    private var theme: SGTaurusThemeSnapshot {
        _ = revision
        return SGTaurusThemeSnapshot.current()
    }
    private var accent: Color { theme.accentColor }
    private var canvas: Color { .black }
    private var hairline: Color {
        theme.isChristmas ? Color(red: 0.96, green: 0.94, blue: 0.90).opacity(0.16) : Color.white.opacity(0.10)
    }

    private var refreshNotifications: [Notification.Name] {
        var names = Set<Notification.Name>([
            Notification.Name("spotifyglass.redesign.accent.didChange")
        ])
        for section in sections {
            for row in section.rows ?? [] {
                if let name = row.refreshOn {
                    names.insert(name)
                }
            }
        }
        return Array(names)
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
        let currentTheme = theme
        let publishers = refreshNotifications.map { NotificationCenter.default.publisher(for: $0) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                consoleHeader(theme: currentTheme)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                commandSearchBar(theme: currentTheme)
                    .padding(.horizontal, 16)

                if sections.count > 1 {
                    sectionJumpRail(theme: currentTheme)
                }

                ForEach(visibleSections) { item in
                    let section = item.section
                    let rows = item.rows
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Rectangle()
                                .fill(currentTheme.isChristmas ? currentTheme.secondaryAccent : accent.opacity(0.75))
                                .frame(width: 2, height: 11)
                            if let title = section.title, !title.isEmpty {
                                Text(title)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(currentTheme.isChristmas ? Color(red: 0.96, green: 0.94, blue: 0.90).opacity(0.85) : .secondary)
                            }
                            Spacer()
                            Text("\(rows.count)")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)

                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.index) { pos, entry in
                                let row = entry.row
                                settingsRow(row, theme: currentTheme)
                                if pos != rows.count - 1 {
                                    Rectangle()
                                        .fill(hairline)
                                        .frame(height: 0.66)
                                        .padding(.leading, row.symbol == nil ? 16 : 56)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(currentTheme.tintColor)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(currentTheme.borderColor, lineWidth: currentTheme.isChristmas ? 0.9 : 0.75)
                                )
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

                Text("Taurus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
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
        .onReceive(Publishers.MergeMany(publishers)) { _ in
            revision += 1
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("OK", role: .cancel) {}
            if alertTitle.contains("unstable") {
                Button("Open GitHub") { SGOpenURL(SGRepoURL) }
            }
        } message: { Text(alertMessage) }
    }

    private func consoleHeader(theme: SGTaurusThemeSnapshot) -> some View {
        ZStack(alignment: .bottomLeading) {
            SGTaurusHero(view: hero)
                .frame(height: 172)
                .clipped()

            LinearGradient(
                colors: theme.isChristmas ? [
                    Color.black.opacity(0.05),
                    Color(red: 0.05, green: 0.14, blue: 0.10).opacity(0.55),
                    Color.black.opacity(0.84)
                ] : [
                    Color.black.opacity(0.0),
                    Color.black.opacity(0.32),
                    Color.black.opacity(0.76)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(alignment: .bottom) {
                Text("Settings")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(theme.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.isChristmas ? Color(red: 0.96, green: 0.94, blue: 0.90) : .white.opacity(0.75))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.black.opacity(0.55))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(theme.borderColor, lineWidth: 0.75)
                            )
                    )
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(theme.borderColor, lineWidth: 0.75))
    }

    private func commandSearchBar(theme: SGTaurusThemeSnapshot) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            TextField("Search settings", text: $search)
                .font(.system(size: 14))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.tintColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(search.isEmpty ? theme.borderColor : theme.accentColor.opacity(0.65), lineWidth: 0.75)
                )
        )
    }

    private func sectionJumpRail(theme: SGTaurusThemeSnapshot) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                jumpChip(title: "All", isSelected: selectedSectionID == nil, theme: theme) {
                    selectedSectionID = nil
                }
                ForEach(sections.indices, id: \.self) { idx in
                    let raw = sections[idx].title ?? "Section \(idx + 1)"
                    let shortTitle = raw.split(separator: " ").first.map(String.init) ?? raw
                    jumpChip(title: shortTitle, isSelected: selectedSectionID == idx, theme: theme) {
                        selectedSectionID = selectedSectionID == idx ? nil : idx
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func jumpChip(title: String, isSelected: Bool, theme: SGTaurusThemeSnapshot, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.black : Color.white.opacity(0.82))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? (theme.isChristmas ? theme.secondaryAccent : theme.accentColor) : theme.tintColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isSelected ? theme.accentColor.opacity(0.85) : theme.borderColor, lineWidth: 0.75)
                        )
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func settingsRow(_ row: SGModRow, theme: SGTaurusThemeSnapshot) -> some View {
        let rowAccent = theme.isChristmas ? theme.secondaryAccent : theme.accentColor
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
                        .font(.system(size: 12, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.secondary)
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
                .tint(rowAccent)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .opacity(waiting ? 0.38 : 1)
            .disabled(waiting)
        } else {
            let waitKey = row.waitsOn ?? ""
            let waiting = !waitKey.isEmpty && !SGFlag(waitKey, false)
            HStack(spacing: 12) {
                if let image = row.image {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 28, height: 28)
                } else if let symbol = row.symbol, !symbol.isEmpty {
                    Image(systemName: symbol).font(.system(size: 16, weight: .regular))
                        .foregroundStyle(theme.isChristmas ? theme.accentColor : Color(uiColor: row.color ?? SGGreen()))
                        .frame(width: 24, height: 24)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title ?? "")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(row.color.map { Color(uiColor: $0) } ?? .white)
                    if let subtitle = row.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let progress = row.progress, progress() >= 0 {
                        ProgressView(value: min(1, progress())).tint(rowAccent).padding(.top, 4)
                    }
                }
                Spacer(minLength: 4)
                if let key = row.key, !key.isEmpty {
                    Toggle(row.title ?? "Setting", isOn: Binding(
                        get: { rowIsOn(row, key: key) },
                        set: { setRow(row, key: key, on: $0) }
                    ))
                    .labelsHidden().toggleStyle(.switch).tint(rowAccent).disabled(isLocked(row, key: key) || waiting)
                    if let info = row.info, !info.isEmpty {
                        Button { presentAlert(row.title ?? "About", info) } label: {
                            Image(systemName: "info.circle").foregroundStyle(.secondary).font(.system(size: 16))
                        }.buttonStyle(.plain).padding(.leading, 2)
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

    private func resolveNavigationController() -> UINavigationController? {
        var candidates: [UIViewController?] = [
            owner,
            owner.navigationController,
            owner.presentedViewController,
            owner.presentingViewController,
            owner.presentingViewController?.navigationController,
            SGTopController(),
            SGTopController()?.navigationController,
        ]
        var seen = Set<ObjectIdentifier>()
        while !candidates.isEmpty {
            guard let current = candidates.removeFirst() else { continue }
            let id = ObjectIdentifier(current)
            if seen.contains(id) { continue }
            seen.insert(id)
            if let nav = current as? UINavigationController {
                return nav
            }
            if let nav = current.navigationController {
                return nav
            }
            candidates.append(current.presentedViewController)
            candidates.append(current.presentingViewController)
        }
        return nil
    }

    private func activate(_ row: SGModRow) {
        if let page = row.page?() {
            if let nav = resolveNavigationController() {
                nav.pushViewController(page, animated: true)
            } else {
                let targetOwner = SGTopController() ?? owner
                SGShowPage(targetOwner, page)
            }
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
