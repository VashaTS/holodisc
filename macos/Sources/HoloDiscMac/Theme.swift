import AppKit
import HoloDiscCore
import SwiftUI

/// Native macOS Pro Studio palette and typography tokens for HoloDisc.
/// Optical stage uses deep obsidian depth so BD-R spectral diffraction stands out;
/// chrome uses native macOS materials, Liquid Glass (macOS 26+), and restrained accent color.
enum Theme {
    // Stage & semantic colors
    static let canvas = Color(hex: 0x06070A)
    static let stageGlow = Color(hex: 0x161E2C)
    static let surfaceElevated = Color.white.opacity(0.055)
    static let surfaceSubtle = Color.white.opacity(0.035)
    static let surfaceHover = Color.white.opacity(0.09)
    static let hairline = Color.white.opacity(0.10)
    static let hairlineSubtle = Color.white.opacity(0.065)

    // Back-compat aliases mapped to refined studio surfaces (no flat web-CSS navy boxes)
    static let panel = Color(hex: 0x12151C)
    static let panelRaised = Color.white.opacity(0.055)
    static let panelHover = Color.white.opacity(0.10)
    static let line = Color.white.opacity(0.09)
    static let lineStrong = Color.white.opacity(0.15)
    static let lineHover = Color.white.opacity(0.24)

    // Text hierarchy (calibrated for dark pro-studio surfaces)
    static let text = Color.primary
    static let textDim = Color.secondary
    static let textFaint = Color.white.opacity(0.45)

    // Restrained accent & semantic states
    static let accent = Color(hex: 0x38BDF8)
    static let plus = Color(hex: 0x38BDF8)
    static let minus = Color(hex: 0xF472B6)
    static let tir = Color(hex: 0x030407)
    static let ok = Color(hex: 0x34D399)
    static let warn = Color(hex: 0xFBBF24)
    static let danger = Color(hex: 0xF87171)
    static let media = Color(hex: 0xA78BFA)
    static let metadata = Color(hex: 0x64748B)

    // Native macOS typography (sentence-case headings, readable labels, tabular digits)
    static let sectionHeader = Font.system(size: 13, weight: .semibold)
    static let subsectionHeader = Font.system(size: 12, weight: .semibold)
    static let label = Font.system(size: 12, weight: .regular)
    static let labelMedium = Font.system(size: 12, weight: .medium)
    static let caption = Font.system(size: 11, weight: .regular)
    static let readout = Font.system(size: 11.5, weight: .regular).monospacedDigit()
    static let mono = Font.system(size: 11, weight: .regular, design: .monospaced)
    static let monoSmall = Font.system(size: 10.5, weight: .regular, design: .monospaced)
    static let section = Font.system(size: 12, weight: .semibold)

    static let inspectorWidth: CGFloat = 308
    static let sidebarWidth: CGFloat = 244
    static let glassStroke = Color.white.opacity(0.12)
    static let backlight = Color(hex: 0x161E2C)

    /// Deep obsidian optical-studio backdrop with a quiet central studio bloom.
    static var studioBackdrop: some View {
        ZStack {
            canvas
            RadialGradient(
                colors: [
                    stageGlow.opacity(0.70),
                    Color(hex: 0x0A0D14).opacity(0.45),
                    canvas.opacity(0),
                ],
                center: .center,
                startRadius: 24,
                endRadius: 560
            )
            RadialGradient(
                colors: [.clear, Color.black.opacity(0.45)],
                center: .center,
                startRadius: 240,
                endRadius: 720
            )
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double(hex >> 16 & 0xFF) / 255,
            green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

// MARK: - Plain-English Creative Copy for Hologram Styles

extension HologramRenderStyle {
    /// Human-friendly creative order: 3D Stereo first, then Sculpted Relief, then Crisp 2D.
    static let creativeOrder: [HologramRenderStyle] = [.stereoParallax3D, .sculpted3D, .crispHologram]

    var creativeLabel: String {
        switch self {
        case .stereoParallax3D: "3D Stereo"
        case .sculpted3D: "Sculpted Relief"
        case .crispHologram: "Crisp 2D"
        }
    }

    var creativeSymbol: String {
        switch self {
        case .stereoParallax3D: "eyeglasses"
        case .sculpted3D: "cube.transparent"
        case .crispHologram: "sparkles.rectangle.stack"
        }
    }

    /// Plain-English explanation of how the burned disc looks in your hand.
    var creativeDescription: String {
        switch self {
        case .stereoParallax3D:
            "True binocular depth. Hold the disc under a single point light and watch each layer float in space."
        case .sculpted3D:
            "Carved 3D metallic sheen with smooth sculptural highlights that shimmer as you tilt."
        case .crispHologram:
            "High-contrast flat diffraction for sharp logos, emblems, and clean rim lettering."
        }
    }
}

// MARK: - Native Liquid Glass & Studio Surfaces

/// Floating studio control bar surface: macOS 26 Liquid Glass with `.ultraThinMaterial`
/// fallback on macOS 14–15, and solid contrast surface when Reduce Transparency is enabled.
struct StudioGlassSurface: ViewModifier {
    var radius: CGFloat = 16
    var capsule: Bool = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            if capsule {
                content
                    .background(Color(hex: 0x1A1E28), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            } else {
                content
                    .background(Color(hex: 0x1A1E28), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            }
        } else if #available(macOS 26.0, *) {
            if capsule {
                content
                    .background(Color(hex: 0x161B24).opacity(0.78), in: Capsule())
                    .glassEffect(.regular.tint(Color(hex: 0x1A202C).opacity(0.55)), in: .capsule)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75))
            } else {
                content
                    .background(Color(hex: 0x161B24).opacity(0.78), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .glassEffect(.regular.tint(Color(hex: 0x1A202C).opacity(0.55)), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75))
            }
        } else {
            if capsule {
                content
                    .background(.ultraThinMaterial, in: Capsule())
                    .background(Color(hex: 0x161B24).opacity(0.65), in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.glassStroke, lineWidth: 0.75))
            } else {
                content
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .background(Color(hex: 0x161B24).opacity(0.65), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Theme.glassStroke, lineWidth: 0.75))
            }
        }
    }
}

extension View {
    /// Floating native glass surface (macOS 26 Liquid Glass / macOS 14–15 `.ultraThinMaterial`).
    func glass(_ radius: CGFloat = 14) -> some View {
        modifier(StudioGlassSurface(radius: radius, capsule: false))
    }

    /// Floating native glass capsule.
    func glassCapsule() -> some View {
        modifier(StudioGlassSurface(radius: 999, capsule: true))
    }

    /// Quiet, translucent grouped surface for sheet sections (no heavy CSS box borders).
    func studioGroupSurface(cornerRadius: CGFloat = 10) -> some View {
        background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.hairlineSubtle, lineWidth: 0.75))
    }
}

// MARK: - Native Inspector & Sheet Building Blocks

/// Clean native macOS inspector section with sentence-case 13pt semibold header.
struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(Theme.sectionHeader)
                .foregroundStyle(.primary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Clean native card for sheet groupings (sentence-case header, subtle translucent fill).
struct Card<Content: View>: View {
    let title: String
    var trailing: AnyView?
    @ViewBuilder var content: Content

    init(_ title: String, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(Theme.sectionHeader)
                    .foregroundStyle(.primary)
                Spacer()
                if let trailing { trailing }
            }
            content
        }
        .padding(14)
        .studioGroupSurface(cornerRadius: 12)
    }
}

/// Sentence-case caption above a control in a sheet, with optional trailing accessory.
struct FieldGroup<Accessory: View, Content: View>: View {
    let title: String
    let accessory: Accessory
    let content: Content

    init(_ title: String, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(Theme.subsectionHeader)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                accessory
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension FieldGroup where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, accessory: { EmptyView() }, content: content)
    }
}

/// Labelled slider with right-aligned tabular readout (restrained styling: accent stays on slider track).
struct InstrumentSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var format: (Double) -> String = { String(format: "%.1f", $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(Theme.label)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(format(value))
                    .font(Theme.readout)
                    .foregroundStyle(.secondary)
            }
            if let step {
                Slider(value: $value, in: range, step: step)
                    .controlSize(.small)
            } else {
                Slider(value: $value, in: range)
                    .controlSize(.small)
            }
        }
        .tint(Theme.accent)
    }
}

/// Key-value readout row with native typography and tabular digits.
struct Readout: View {
    let label: String
    let value: String
    var color: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(Theme.label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(Theme.readout)
                .foregroundStyle(color)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// Native macOS inline banner for readiness / warnings / notices.
struct NativeBanner: View {
    enum Tone { case ok, warn, accent, danger }

    let text: String
    let symbol: String
    var tone: Tone = .accent

    private var color: Color {
        switch tone {
        case .ok: Theme.ok
        case .warn: Theme.warn
        case .accent: Theme.accent
        case .danger: Theme.danger
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .padding(.top, 1)
            Text(text)
                .font(Theme.label)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(color.opacity(0.30), lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }
}

/// Collapsed-by-default native disclosure with trailing chevron and full-row clickable hit target.
struct QuietDisclosure<Content: View>: View {
    let title: String
    @State private var expanded: Bool
    @State private var hovered = false
    @ViewBuilder var content: Content

    init(_ title: String, initiallyExpanded: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self._expanded = State(initialValue: initiallyExpanded)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .font(Theme.subsectionHeader)
                        .foregroundStyle(expanded ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(expanded ? Theme.accent : .secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .animation(.easeInOut(duration: 0.18), value: expanded)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    hovered ? Theme.surfaceSubtle : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .accessibilityLabel(title)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    content
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Compact semantic status pill (used sparingly for genuine drive/credential readiness).
struct StatusPill: View {
    enum Tone { case ok, warn, neutral, accent }
    let text: String
    var symbol: String?
    var tone: Tone = .neutral

    var color: Color {
        switch tone {
        case .ok: Theme.ok
        case .warn: Theme.warn
        case .neutral: .secondary
        case .accent: Theme.accent
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .foregroundStyle(tone == .neutral ? Color.primary.opacity(0.8) : color)
        .background(
            tone == .neutral ? Theme.surfaceElevated : color.opacity(0.13),
            in: Capsule()
        )
        .overlay(
            Capsule().strokeBorder(
                tone == .neutral ? Theme.hairline : color.opacity(0.32),
                lineWidth: 0.75
            )
        )
    }
}

/// Tactile native chip button for presets & quick prompts.
struct ChipButton: View {
    let title: String
    var symbol: String?
    var selected = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(selected ? Color.black.opacity(0.92) : (hovered ? .primary : .secondary))
            .background(
                selected ? Theme.accent : (hovered ? Theme.surfaceHover : Theme.surfaceElevated),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(selected ? Color.clear : Theme.hairline, lineWidth: 0.75)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Left-to-right flow that wraps onto new lines (probe chips, tags). A child
/// wider than the row is squeezed to the row instead of spilling out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(subviews, width: bounds.width)
        for (subview, frame) in zip(subviews, rows.frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width { size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + rowHeight))
    }
}

/// Native macOS segmented control (`NSSegmentedControl`) whose equal-width segments fill the row.
struct SegmentedRow<Value: Hashable>: NSViewRepresentable {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: options.map(\.label),
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.changed(_:))
        )
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.setAccessibilityLabel(title)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if control.segmentCount != options.count { control.segmentCount = options.count }
        for (index, option) in options.enumerated() where control.label(forSegment: index) != option.label {
            control.setLabel(option.label, forSegment: index)
        }
        control.selectedSegment = options.firstIndex { $0.value == selection } ?? -1
        control.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        let natural = nsView.fittingSize
        guard let width = proposal.width, width.isFinite, width > 0 else { return natural }
        return CGSize(width: width, height: natural.height)
    }

    @MainActor final class Coordinator: NSObject {
        var parent: SegmentedRow

        init(_ parent: SegmentedRow) { self.parent = parent }

        @objc func changed(_ sender: NSSegmentedControl) {
            let index = sender.selectedSegment
            guard parent.options.indices.contains(index) else { return }
            parent.selection = parent.options[index].value
        }
    }
}
