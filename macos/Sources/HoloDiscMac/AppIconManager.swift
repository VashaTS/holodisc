import AppKit
import Observation
import SwiftUI

/// Real-BD-R photorealistic app icons bundled with HoloDisc.
/// `catScan` (04) is the default bundle icon; users can switch live in Settings (⌘,).
enum HoloDiscAppIcon: String, CaseIterable, Identifiable, Codable, Sendable {
    case catScan = "cat-scan"
    case sculptedCharms = "sculpted-charms"
    case cosmicSaturn = "cosmic-saturn"
    case luminousSparkles = "luminous-sparkles"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .catScan: "Obsidian Cat"
        case .sculptedCharms: "Rose Charms"
        case .cosmicSaturn: "Cobalt Saturn"
        case .luminousSparkles: "Silver Sparkles"
        }
    }

    var fileName: String { "\(rawValue).png" }

    /// Resolves the PNG from either the packaged `.app` bundle (`Contents/Resources/AppIcons`)
    /// or SwiftPM's `Bundle.module` (`AppIcons`) during development builds.
    func imageURL() -> URL? {
        if let appRes = Bundle.main.resourceURL?.appending(path: "AppIcons/\(fileName)"),
           FileManager.default.fileExists(atPath: appRes.path) {
            return appRes
        }
        if let modURL = Bundle.module.url(forResource: rawValue, withExtension: "png", subdirectory: "AppIcons") {
            return modURL
        }
        if let directURL = Bundle.main.url(forResource: rawValue, withExtension: "png", subdirectory: "AppIcons") {
            return directURL
        }
        return nil
    }

    func nsImage() -> NSImage? {
        guard let url = imageURL() else { return nil }
        return NSImage(contentsOf: url)
    }
}

@MainActor
@Observable
final class AppIconManager {
    static let shared = AppIconManager()
    private static let defaultsKey = "HoloDisc.selectedAppIcon.v1"

    private(set) var selected: HoloDiscAppIcon
    private var thumbnailCache: [HoloDiscAppIcon: NSImage] = [:]
    private var dockIconCache: [HoloDiscAppIcon: NSImage] = [:]

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.defaultsKey),
           let saved = HoloDiscAppIcon(rawValue: raw) {
            selected = saved
        } else {
            selected = .catScan
        }
    }

    func select(_ icon: HoloDiscAppIcon) {
        selected = icon
        UserDefaults.standard.set(icon.rawValue, forKey: Self.defaultsKey)
        HapticManager.shared.detent()
        applyCurrentIcon()
    }

    func applyCurrentIcon() {
        // When the default Icon Composer icon is active and bundled in a real .app with Assets.car,
        // nil lets macOS render the native Liquid Glass Icon Composer asset at exact system scale.
        if selected == .catScan,
           Bundle.main.bundleURL.pathExtension == "app",
           let res = Bundle.main.resourceURL,
           FileManager.default.fileExists(atPath: res.appending(path: "Assets.car").path) {
            NSApp.applicationIconImage = nil
            return
        }
        guard let image = dockIconImage(for: selected) else { return }
        NSApp.applicationIconImage = image
    }

    /// Full-bleed square artwork for crisp in-app previews (Settings, About, Onboarding).
    func image(for icon: HoloDiscAppIcon) -> NSImage? {
        if let cached = thumbnailCache[icon] { return cached }
        guard let loaded = icon.nsImage() else { return nil }
        thumbnailCache[icon] = loaded
        return loaded
    }

    /// Apple macOS HIG-compliant Dock icon: 824×824 continuous squircle centered with 100 px
    /// padding on a 1024×1024 transparent canvas and subtle system drop shadow, matching
    /// Icon Composer / Safari / Finder scale and corner curvature pixel-for-pixel.
    func dockIconImage(for icon: HoloDiscAppIcon) -> NSImage? {
        if let cached = dockIconCache[icon] { return cached }
        guard let source = image(for: icon) else { return nil }

        let canvasSize = NSSize(width: 1024, height: 1024)
        let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
        let continuousSquircle = RoundedRectangle(cornerRadius: 185.4, style: .continuous)
            .path(in: squircleRect)
            .cgPath

        let rendered = NSImage(size: canvasSize, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            // Cast drop shadow directly from the clipped full-bleed squircle via a transparency
            // layer so no opaque backing shape can ever peek out at the corners.
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -14),
                blur: 24,
                color: NSColor.black.withAlphaComponent(0.28).cgColor
            )
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)

            ctx.saveGState()
            ctx.addPath(continuousSquircle)
            ctx.clip()
            source.draw(
                in: squircleRect,
                from: NSRect(origin: .zero, size: source.size),
                operation: .sourceOver,
                fraction: 1.0
            )
            // Subtle inner glass rim specular matching macOS Tahoe app icons
            ctx.addPath(continuousSquircle)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
            ctx.setLineWidth(3.0)
            ctx.strokePath()
            ctx.restoreGState()

            ctx.endTransparencyLayer()
            ctx.restoreGState()
            return true
        }
        rendered.size = NSSize(width: 512, height: 512)
        dockIconCache[icon] = rendered
        return rendered
    }
}

// MARK: - App Appearance (System / Light / Dark)

enum HoloDiscAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
@Observable
final class AppearanceManager {
    static let shared = AppearanceManager()
    private static let defaultsKey = "HoloDisc.appearance.v1"

    var selected: HoloDiscAppearance {
        didSet {
            UserDefaults.standard.set(selected.rawValue, forKey: Self.defaultsKey)
            applyCurrentAppearance()
        }
    }

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.defaultsKey),
           let saved = HoloDiscAppearance(rawValue: raw) {
            selected = saved
        } else {
            selected = .dark
        }
    }

    func applyCurrentAppearance() {
        let appearance = selected.nsAppearance
        NSApp.appearance = appearance
        for window in NSApp.windows {
            window.appearance = appearance
        }
    }
}

// MARK: - Settings Appearance & App Icon Switcher

struct AppIconPickerSection: View {
    @Bindable var manager: AppIconManager = .shared
    @Bindable var appearance: AppearanceManager = .shared
    @Bindable var haptics: HapticManager = .shared
    @Bindable var burnMonitor: BurnLiveActivityController = .shared

    var body: some View {
        Section("Theme") {
            LabeledContent("Appearance") {
                Picker("Appearance", selection: $appearance.selected) {
                    ForEach(HoloDiscAppearance.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
        }

        Section("App Icon") {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(minimum: 90), spacing: 10), count: 4),
                spacing: 10
            ) {
                ForEach(HoloDiscAppIcon.allCases) { icon in
                    AppIconOptionTile(
                        icon: icon,
                        image: manager.image(for: icon),
                        isSelected: manager.selected == icon
                    ) {
                        manager.select(icon)
                    }
                }
            }
            .padding(.vertical, 4)
        }

        Section {
            Toggle("Trackpad Haptic Feedback", isOn: $haptics.isEnabled)
                .onChange(of: haptics.isEnabled) { _, enabled in
                    if enabled { haptics.detent() }
                }
        } header: {
            Text("Interaction")
        } footer: {
            Text("Subtle Force Touch feedback when snapping to guides, switching modes, or completing a burn.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }

        Section {
            Toggle("Live Burn Activity", isOn: $burnMonitor.liveActivityEnabled)
            Toggle("Burn Completion Notifications", isOn: $burnMonitor.notificationsEnabled)
        } header: {
            Text("Burn Status & Notifications")
        } footer: {
            Text("Shows live burn duration, remaining ETA, and progress in macOS Live Activities, the menu bar, and the Dock, and sends a native macOS notification when a burn finishes or fails.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
    }
}

private struct AppIconOptionTile: View {
    let icon: HoloDiscAppIcon
    let image: NSImage?
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 68, height: 68)
                    } else {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(Theme.surfaceElevated)
                            .frame(width: 68, height: 68)
                    }

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white, Theme.accent)
                            .offset(x: 3, y: 3)
                    }
                }

                Text(icon.label)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .background(
                isSelected
                    ? Theme.accent.opacity(0.14)
                    : (hovered ? Theme.surfaceSubtle : .clear),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent.opacity(0.65) : .clear, lineWidth: 1.25)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("Use \(icon.label) as the HoloDisc app icon")
    }
}
