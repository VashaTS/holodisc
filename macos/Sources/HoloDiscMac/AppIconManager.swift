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
        case .catScan: "Cat Scan"
        case .sculptedCharms: "Sculpted Charms"
        case .cosmicSaturn: "Cosmic Saturn"
        case .luminousSparkles: "Luminous Sparkles"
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
        applyCurrentIcon()
    }

    func applyCurrentIcon() {
        guard let image = image(for: selected) else { return }
        NSApp.applicationIconImage = image
    }

    func image(for icon: HoloDiscAppIcon) -> NSImage? {
        if let cached = thumbnailCache[icon] { return cached }
        guard let loaded = icon.nsImage() else { return nil }
        thumbnailCache[icon] = loaded
        return loaded
    }
}

// MARK: - Settings App Icon Switcher

struct AppIconPickerSection: View {
    @Bindable var manager: AppIconManager = .shared

    var body: some View {
        Section {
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
        } header: {
            Text("App Icon")
        } footer: {
            Text("Updates the Dock and app switcher icon immediately and persists across launches.")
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
        .help("Use \(icon.label) as the HoloDisc app icon")
    }
}
