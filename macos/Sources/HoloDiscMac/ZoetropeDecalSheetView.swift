import AppKit
import HoloDiscCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Live Preview Mode

private enum ZoetropePreviewMode: String, CaseIterable, Identifiable {
    case strobeLocked
    case rawSpin
    case staticGuides

    var id: String { rawValue }

    var label: String {
        switch self {
        case .strobeLocked: "Strobe Locked"
        case .rawSpin: "Raw Spin"
        case .staticGuides: "Static + Guides"
        }
    }

    var helpText: String {
        switch self {
        case .strobeLocked: "Samples disc rotation every 1 / target FPS so you see the exact camera/strobe zoetrope animation"
        case .rawSpin: "Continuous real-time spin at display refresh rate (shows un-strobed motion & aliasing)"
        case .staticGuides: "Flat stationary disc with 1:1 cut guides, spindle cutout, and frame numbers"
        }
    }
}

private enum StockPickerKind: String, CaseIterable, Identifiable {
    case verbatim, standard, sticker, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .verbatim: "Verbatim 22–118"
        case .standard: "Standard 40–118"
        case .sticker: "Sticker 15–118"
        case .custom: "Custom"
        }
    }
}

// MARK: - Zoetrope Decal Studio Sheet

/// Interactive spinning-disc zoetrope decal designer, live strobe/camera-locked turntable preview,
/// 1:1 macOS NSPrintOperation print dialog, 1:1 PDF exporter, and 600 DPI direct-to-disc PNG exporter.
struct ZoetropeDecalSheetView: View {
    @Bindable var model: StudioModel
    @Environment(\.dismiss) private var dismiss

    @State private var config = ZoetropeDecalConfig()
    @State private var previewMode: ZoetropePreviewMode = .strobeLocked
    @State private var isPlaying = true
    @State private var showOverlays = true

    @State private var customInnerMm: Double = 22.0
    @State private var customOuterMm: Double = 118.0
    @State private var stockKind: StockPickerKind = .verbatim

    @State private var importedFrames: [ZoetropeImportedFrame] = []
    @State private var importedSourceLabel: String?
    @State private var importDropTargeted = false
    @State private var importRevision = 0

    @State private var cachedPreview: CGImage?
    @State private var isRendering = false
    @State private var isExporting = false
    @State private var renderTask: Task<Void, Never>?
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false

    @State private var runStartDate = Date()
    @State private var pausedElapsed: TimeInterval = 0

    private var warnings: [ZoetropeWarning] {
        ZoetropeValidation.warnings(for: config, importedFrameCount: importedFrames.count)
    }

    private var renderFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(config)
        hasher.combine(showOverlays)
        hasher.combine(previewMode == .staticGuides)
        hasher.combine(importRevision)
        if config.sourceKind == .activeProject {
            hasher.combine(model.project)
        }
        return hasher.finalize()
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            HStack(spacing: 0) {
                previewStage
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                controlsPanel
                    .frame(width: 440)
                    .frame(maxHeight: .infinity)
            }
            Divider()
            footerBar
        }
        .frame(minWidth: 940, idealWidth: 1020, minHeight: 620, idealHeight: 680)
        .tint(Theme.accent)
        .onAppear {
            let trimmed = model.project.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                config.title = trimmed
            }
            runStartDate = Date()
            schedulePreviewRender(immediate: true)
        }
        .onDisappear {
            renderTask?.cancel()
        }
        .onChange(of: renderFingerprint) { _, _ in
            schedulePreviewRender(immediate: false)
        }
    }

    // MARK: Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Theme.accent.opacity(0.15))
                Image(systemName: "record.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 1) {
                Text("Zoetrope Decal Studio")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(config.stock.shortLabel)
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            syncStatusPill
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var syncStatusPill: some View {
        let drift = config.angularDriftDegPerStep
        if !config.motionMode.isInPlace {
            return StatusPill(
                text: String(format: "%@ · %+.1f°/step", config.motionMode.label, drift),
                symbol: "arrow.trianglehead.2.clockwise",
                tone: .accent
            )
        } else if config.isHarmonicallyLocked {
            return StatusPill(
                text: String(format: "Locked · %.1f Hz · 0.0° drift", config.syncStrobeHz),
                symbol: "checkmark.circle.fill",
                tone: .ok
            )
        } else {
            return StatusPill(
                text: String(format: "Drift %+.1f°/step", drift),
                symbol: "exclamationmark.triangle.fill",
                tone: .warn
            )
        }
    }

    // MARK: Left Preview Stage

    private var previewStage: some View {
        ZStack {
            Theme.studioBackdrop
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Picker("Preview Mode", selection: $previewMode) {
                        ForEach(ZoetropePreviewMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 340)
                    .help(previewMode.helpText)

                    Spacer()

                    if isRendering {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)

                Spacer(minLength: 4)

                spinningDiscTurntable
                    .frame(width: 452, height: 452)

                Spacer(minLength: 4)

                transportAndTelemetryBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
            }
        }
    }

    private var spinningDiscTurntable: some View {
        let activeSpin = isPlaying && previewMode != .staticGuides
        return TimelineView(.animation(paused: !activeSpin)) { context in
            let elapsed = activeSpin
                ? pausedElapsed + max(0, context.date.timeIntervalSince(runStartDate))
                : pausedElapsed
            let sampleTime: Double = {
                switch previewMode {
                case .staticGuides:
                    return 0.0
                case .rawSpin:
                    return elapsed
                case .strobeLocked:
                    return ZoetropeTiming.strobeSampleTime(elapsedSeconds: elapsed, targetFPS: config.targetFPS)
                }
            }()
            let discAngleRad = previewMode == .staticGuides
                ? 0.0
                : ZoetropeTiming.discRotationRadians(atTime: sampleTime, rpm: config.rpm, spinDirection: config.spinDirection)
            let activeFrame = ZoetropeTiming.activeFrameIndexAtViewingGate(
                atTime: sampleTime,
                rpm: config.rpm,
                frameCount: config.clampedFrameCount,
                spinDirection: config.spinDirection
            )

            ZStack {
                // Soft platter shadow beneath the 120 mm disc.
                Circle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: 422, height: 422)
                    .blur(radius: 18)
                    .offset(y: 6)

                if let cgImage = cachedPreview {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 420, height: 420)
                        .rotationEffect(.radians(discAngleRad))
                } else {
                    Circle()
                        .fill(Theme.panelRaised)
                        .frame(width: 420, height: 420)
                        .overlay(ProgressView())
                }

                // Stationary 12 o'clock viewing gate reticle & live frame badge.
                if showOverlays || previewMode == .staticGuides {
                    viewingGateOverlay(activeFrame: activeFrame, isStatic: previewMode == .staticGuides)
                }
            }
        }
    }

    private func viewingGateOverlay(activeFrame: Int, isStatic: Bool) -> some View {
        let n = config.clampedFrameCount
        let sectorDeg = min(36.0, max(10.0, 360.0 / Double(n)))
        return ZStack {
            // 12 o'clock viewing gate framing arc at the outer edge.
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(isStatic ? Theme.warn : Theme.accent)
                        .frame(width: 6, height: 6)
                    Text(isStatic
                         ? "12h INDEX · \(config.stock.shortLabel)"
                         : String(format: "GATE 12h · FRAME %02d / %02d", activeFrame, n))
                        .font(Theme.monoSmall)
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Theme.panel.opacity(0.88), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1))

                // Subtle triangular pointer aiming down onto the 12 o'clock frame window.
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Theme.accent)

                Spacer()
            }
            .frame(height: 452)

            // Wedge gate bracket highlighting the 12 o'clock viewing window.
            ViewingGateWedgeShape(
                innerFraction: CGFloat(config.trackBands.outerTrackMm.lowerBound / ZoetropeUnits.discOuterRadiusMm),
                outerFraction: CGFloat(config.trackBands.outerTrackMm.upperBound / ZoetropeUnits.discOuterRadiusMm),
                spanDegrees: sectorDeg
            )
            .stroke(Theme.accent.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            .frame(width: 420, height: 420)
            .allowsHitTesting(false)
        }
        .allowsHitTesting(false)
    }

    private var transportAndTelemetryBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    togglePlayback()
                } label: {
                    Label(isPlaying ? "Pause" : "Spin", systemImage: isPlaying ? "pause.fill" : "play.fill")
                        .font(Theme.label)
                        .frame(minWidth: 66)
                }
                .buttonStyle(.borderedProminent)
                .tint(isPlaying ? Theme.panelRaised : Theme.accent)
                .disabled(previewMode == .staticGuides)
                .help("Play or pause the live spinning preview")

                Button {
                    config.spinDirection = config.spinDirection.toggled
                } label: {
                    Label(config.spinDirection.shortLabel, systemImage: config.spinDirection.symbol)
                        .font(Theme.label)
                }
                .buttonStyle(.bordered)
                .help("Flip spin direction CW ↔ CCW (automatically re-orders frames physically)")

                Toggle(isOn: $showOverlays) {
                    Label("Overlays", systemImage: "viewfinder")
                        .font(Theme.label)
                }
                .toggleStyle(.button)
                .controlSize(.regular)
                .help("Toggle frame numbers 0..N-1, 12 o'clock viewing gate reticle, and cut rings")

                Spacer()

                Text(previewMode == .strobeLocked
                     ? "Strobe @ \(Int(config.targetFPS.rounded())) fps"
                     : previewMode == .rawSpin ? "60Hz Display" : "Flat 1:1 Inspection")
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.textDim)
            }

            HStack(spacing: 12) {
                Text(String(format: "Strobe %.1f Hz", config.syncStrobeHz))
                Text("·")
                Text(String(format: "Drift %+.1f°", config.angularDriftDegPerStep))
                    .foregroundStyle(abs(config.angularDriftDegPerStep) < 0.05 ? Theme.ok : Theme.warn)
                Text("·")
                Text("Shutter ≤ \(config.formattedShutterSpeed)")
                Text("·")
                Text(String(format: "Rim %.2f m/s", config.rimTangentialSpeedMetersPerSecond))
            }
            .font(Theme.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glass(14)
    }

    // MARK: Right Controls Panel

    private var controlsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sourceCard
                rpmAndSyncCard
                geometryAndPrintCard
            }
            .padding(20)
        }
    }

    // MARK: Card 1 — Animation Source & Palette

    private var sourceCard: some View {
        Card("Animation Source & Palette") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Source", selection: $config.sourceKind) {
                    ForEach(ZoetropeSourceKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch config.sourceKind {
                case .preset:
                    presetSourceControls
                case .activeProject:
                    activeProjectSummary
                case .importedSequence:
                    importedSequenceControls
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Print Palette").font(Theme.subsectionHeader).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), spacing: 6)], spacing: 6) {
                        ForEach(ZoetropePrintPalette.allCases) { pal in
                            paletteChip(pal)
                        }
                    }
                    Text(config.palette.subtitle)
                        .font(Theme.monoSmall)
                        .foregroundStyle(Theme.textDim)
                }

                HStack(spacing: 8) {
                    Text("Hub Label").font(Theme.label).foregroundStyle(Theme.textDim)
                    TextField("HOLODISC", text: $config.title)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.label)
                }
            }
        }
    }

    private var presetSourceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(ZoetropeArtPreset.allCases) { preset in
                    ChipButton(
                        title: preset.label,
                        symbol: preset.symbol,
                        selected: config.artPreset == preset
                    ) {
                        config.artPreset = preset
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if config.artPreset == .sculpted3DSpin {
                VStack(alignment: .leading, spacing: 5) {
                    Text("3D Shape").font(Theme.subsectionHeader).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 5)], spacing: 5) {
                        ForEach(ParametricShape.allCases) { shape in
                            ChipButton(
                                title: shape.label,
                                symbol: shape.symbol,
                                selected: config.sculptedShape == shape
                            ) {
                                config.sculptedShape = shape
                            }
                        }
                    }
                }
            }

            Text(config.artPreset.subtitle)
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var activeProjectSummary: some View {
        let visibleLayers = model.project.layers.filter(\.isVisible)
        let flipbookCount = model.project.animation.flipbook?.frames.count ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            Readout(label: "Project", value: model.project.title)
            Readout(
                label: "Active Layers",
                value: flipbookCount > 0
                    ? "Flipbook · \(flipbookCount) frames"
                    : "\(visibleLayers.count) visible · \((model.project.animation.preset ?? .spin).label)"
            )
            Text(flipbookCount > 0
                 ? "Resamples your project's tilt flipbook evenly across \(config.clampedFrameCount) zoetrope sectors."
                 : "Renders \(config.clampedFrameCount) animated 3D snapshots of your active HoloDisc layers around the ring.")
                .font(Theme.monoSmall)
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(Theme.panelRaised.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line))
    }

    private var importedSequenceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                chooseImportedSequence()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: importedFrames.isEmpty ? "photo.badge.plus" : "photo.stack.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(importedFrames.isEmpty ? Theme.textDim : Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        if let label = importedSourceLabel, !importedFrames.isEmpty {
                            Text(label).font(Theme.label).foregroundStyle(Theme.text)
                            Text("\(importedFrames.count) RGBA frames → resampled to \(config.clampedFrameCount) sectors")
                                .font(Theme.monoSmall).foregroundStyle(Theme.ok)
                        } else {
                            Text("Import GIF, APNG, or Image Sequence…")
                                .font(Theme.label).foregroundStyle(Theme.text)
                            Text("Drop files here or click to select color frames")
                                .font(Theme.monoSmall).foregroundStyle(Theme.textDim)
                        }
                    }
                    Spacer()
                }
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(importDropTargeted ? Theme.accent.opacity(0.14) : Theme.panelRaised.opacity(0.65),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                    importDropTargeted ? Theme.accent : Theme.line,
                    style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                ))
            }
            .buttonStyle(.plain)
            .onDrop(of: [.fileURL], isTargeted: $importDropTargeted) { providers in
                Task {
                    let urls = await StudioModel.urls(from: providers)
                    if !urls.isEmpty { loadImportedURLs(urls) }
                }
                return true
            }

            HStack {
                Text("Frame Orientation").font(Theme.label).foregroundStyle(Theme.textDim)
                Spacer()
                Picker("Orientation", selection: $config.frameOrientation) {
                    ForEach(ZoetropeFrameOrientation.allCases) { orient in
                        Text(orient.label).tag(orient)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 230)
            }

            if !importedFrames.isEmpty {
                HStack {
                    Spacer()
                    Button("Clear Frames") {
                        importedFrames = []
                        importedSourceLabel = nil
                        importRevision &+= 1
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func paletteChip(_ palette: ZoetropePrintPalette) -> some View {
        let selected = config.palette == palette
        let swatch = paletteSwatchColor(palette)
        return Button {
            config.palette = palette
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(swatch.0)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(swatch.1, lineWidth: 1.5))
                Text(palette.label)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(selected ? Theme.canvas : Theme.text)
            .background(selected ? Theme.accent : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.clear : Theme.line))
        }
        .buttonStyle(.plain)
    }

    private func paletteSwatchColor(_ palette: ZoetropePrintPalette) -> (Color, Color) {
        switch palette {
        case .obsidianGold: (Color(hex: 0x0C0E16), Color(hex: 0xF2C452))
        case .holographicPrism: (Color(hex: 0x10142C), Color(hex: 0x38DDF8))
        case .highContrastInk: (Color(hex: 0x0A0B0E), Color(hex: 0xF54536))
        case .neonCyber: (Color(hex: 0x080A20), Color(hex: 0xFA38AD))
        case .inkSaverMinimal: (Color.white, Color(hex: 0x1A2133))
        }
    }

    // MARK: Card 2 — RPM & Strobe Sync

    private var rpmAndSyncCard: some View {
        Card("RPM & Strobe Sync") {
            VStack(alignment: .leading, spacing: 10) {
                // Target Camera / Strobe FPS presets
                VStack(alignment: .leading, spacing: 5) {
                    Text("Camera / Strobe FPS").font(Theme.subsectionHeader).foregroundStyle(.secondary)
                    Picker("Target FPS", selection: $config.targetFPS) {
                        ForEach(ZoetropeTiming.fpsPresets, id: \.self) { fps in
                            Text("\(Int(fps)) fps").tag(fps)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                // Spin RPM slider + quick presets
                InstrumentSlider(
                    label: "Disc Spin Speed",
                    value: $config.rpm,
                    range: 20...660,
                    format: { String(format: "%.1f RPM", $0) }
                )

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 5)], spacing: 5) {
                    ForEach(ZoetropeRPMPreset.all) { preset in
                        let isSelected = abs(config.rpm - preset.rpm) < 0.25
                        Button {
                            config.rpm = preset.rpm
                            config.targetFPS = preset.suggestedFPS
                            config.frameCount = preset.suggestedFrames
                        } label: {
                            Text(preset.label)
                                .font(Theme.monoSmall)
                                .monospacedDigit()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .foregroundStyle(isSelected ? Theme.canvas : Theme.text)
                                .background(isSelected ? Theme.accent : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isSelected ? Color.clear : Theme.line))
                        }
                        .buttonStyle(.plain)
                        .help("\(preset.label) RPM · \(preset.detail)")
                    }
                }

                // Frame count slider
                InstrumentSlider(
                    label: "Animation Frames (N)",
                    value: Binding(
                        get: { Double(config.frameCount) },
                        set: { config.frameCount = ZoetropeTiming.clampFrameCount(Int($0.rounded())) }
                    ),
                    range: Double(ZoetropeTiming.frameCountRange.lowerBound)...Double(ZoetropeTiming.frameCountRange.upperBound),
                    step: 1,
                    format: { "\(Int($0)) frames" }
                )

                // Motion mode + one-click sync buttons
                HStack(spacing: 8) {
                    Menu {
                        Button("In Place (Exact Lock)") { config.motionMode = .inPlace }
                        Divider()
                        Button("Drift Forward (+1 slot)") { config.motionMode = .drifting(stepOffset: 1) }
                        Button("Drift Reverse (-1 slot)") { config.motionMode = .drifting(stepOffset: -1) }
                        Button("Drift Fast Forward (+2)") { config.motionMode = .drifting(stepOffset: 2) }
                        Button("Drift Fast Reverse (-2)") { config.motionMode = .drifting(stepOffset: -2) }
                    } label: {
                        Label(config.motionMode.label, systemImage: "arrow.trianglehead.2.clockwise")
                            .font(Theme.label)
                    }
                    .controlSize(.small)

                    Spacer()

                    Button {
                        config.syncRPMToFrames()
                    } label: {
                        Label("Sync RPM", systemImage: "lock.fill")
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Set exact RPM so N × RPM / 60 matches target FPS")

                    Button {
                        config.syncFramesToRPM()
                    } label: {
                        Label("Sync Frames", systemImage: "square.grid.3x3")
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Set optimal frame count N for the current RPM and target FPS")
                }

                Divider().overlay(Theme.line)

                Readout(label: "Spin Direction", value: config.spinDirection.label)
                Readout(label: "Sync Strobe Rate", value: String(format: "%.2f Hz (%.2f rev/s)", config.syncStrobeHz, config.rotationsPerSecond))
                Readout(
                    label: "Angular Drift / Step",
                    value: String(format: "%+.2f°", config.angularDriftDegPerStep),
                    color: abs(config.angularDriftDegPerStep) < 0.05 ? Theme.ok : Theme.warn
                )
                Readout(label: "Max Shutter (No Blur)", value: "≤ \(config.formattedShutterSpeed)", color: Theme.accent)
                Readout(
                    label: "Outer Rim Speed",
                    value: String(format: "%.2f m/s @ r %.0f mm", config.rimTangentialSpeedMetersPerSecond, config.stock.printableOuterRadiusMm)
                )

                if !warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(warnings) { warning in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: warning.severity == .caution ? "exclamationmark.triangle.fill" : "info.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(warning.severity == .caution ? Theme.warn : Theme.accent)
                                Text(warning.message)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textDim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background((warning.severity == .caution ? Theme.warn : Theme.accent).opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
        }
    }

    // MARK: Card 3 — Disc Geometry & Print Setup

    private var geometryAndPrintCard: some View {
        Card("Disc Geometry & 1:1 Print") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Disc Stock").font(Theme.subsectionHeader).foregroundStyle(.secondary)
                    Picker("Disc Stock", selection: $stockKind) {
                        ForEach(StockPickerKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: stockKind) { _, newKind in
                        applyStockKind(newKind)
                    }
                    Text(config.stock.subtitle)
                        .font(Theme.monoSmall)
                        .foregroundStyle(Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if stockKind == .custom {
                    VStack(spacing: 6) {
                        InstrumentSlider(
                            label: "Inner Diameter",
                            value: $customInnerMm,
                            range: 15...100,
                            step: 0.5,
                            format: { String(format: "%.1f mm", $0) }
                        )
                        InstrumentSlider(
                            label: "Outer Diameter",
                            value: $customOuterMm,
                            range: 40...119,
                            step: 0.5,
                            format: { String(format: "%.1f mm", $0) }
                        )
                    }
                    .onChange(of: customInnerMm) { _, _ in applyStockKind(.custom) }
                    .onChange(of: customOuterMm) { _, _ in applyStockKind(.custom) }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Ring Layout").font(Theme.subsectionHeader).foregroundStyle(.secondary)
                    Toggle("Outer Technics Strobe Calibration Rim (\(config.clampedFrameCount) ticks)", isOn: $config.includeOuterStrobeRim)
                        .font(Theme.label)
                    Toggle("Middle Counter-Rotating Track", isOn: $config.includeMiddleRing)
                        .font(Theme.label)
                    Toggle("Inner Hub Title & Sync Specs Badge", isOn: $config.includeHubBadge)
                        .font(Theme.label)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("1:1 Print Sheet").font(Theme.subsectionHeader).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Picker("Paper", selection: $config.paperSize) {
                            ForEach(ZoetropePaperSize.allCases) { size in
                                Text(size.label).tag(size)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        Picker("Layout", selection: $config.sheetLayout) {
                            ForEach(ZoetropeSheetLayout.allCases) { layout in
                                Text(layout.label).tag(layout)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    Toggle("Cut Guides (118 mm / inner ring / 15 mm hole + crosshair)", isOn: $config.includeCutGuides)
                        .font(Theme.label)
                    Toggle("1.0 mm Ink Bleed (\(String(format: "%.0f–%.0f mm", config.stock.inkInnerDiameterMm(includeBleed: true), config.stock.inkOuterDiameterMm(includeBleed: true))))",
                           isOn: $config.includeBleed)
                        .font(Theme.label)
                    Toggle("50.0 mm Physical Calibration Ruler", isOn: $config.includeCalibrationRuler)
                        .font(Theme.label)
                    Toggle("Technical Sync Caption", isOn: $config.includeTechnicalCaption)
                        .font(Theme.label)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
    }

    // MARK: Footer Actions

    private var footerBar: some View {
        HStack(spacing: 10) {
            if let message = feedbackMessage {
                HStack(spacing: 6) {
                    Image(systemName: feedbackIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(feedbackIsError ? Theme.danger : Theme.ok)
                    Text(message)
                        .font(Theme.monoSmall)
                        .foregroundStyle(feedbackIsError ? Theme.danger : Theme.textDim)
                        .lineLimit(1)
                }
            } else {
                Text("1:1 Scale · 72 pt / 25.4 mm PDF · \(ZoetropeUnits.directDiscPixelSize)×\(ZoetropeUnits.directDiscPixelSize) px (600 DPI) PNG")
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.textFaint)
            }

            Spacer()

            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)

            Button {
                exportDirectDiscPNG()
            } label: {
                Label("Export 600 DPI PNG…", systemImage: "photo")
            }
            .disabled(isExporting)
            .help("Export 2835×2835 px (600 DPI) transparent direct-to-disc PNG for Canon/Epson CD/BD trays")

            Button {
                exportPDF()
            } label: {
                Label("Export 1:1 PDF…", systemImage: "doc.richtext")
            }
            .disabled(isExporting)
            .help("Export exact 1:1 physical-scale vector PDF with cut guides & 50 mm verification ruler")

            Button {
                printDecalSheet()
            } label: {
                Label("Print…", systemImage: "printer.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(isExporting)
            .keyboardShortcut(.defaultAction)
            .help("Open macOS Print dialog locked to 100% physical scale")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: Actions & Async Rendering

    private func togglePlayback() {
        if isPlaying {
            pausedElapsed += max(0, Date().timeIntervalSince(runStartDate))
            isPlaying = false
        } else {
            runStartDate = Date()
            isPlaying = true
        }
    }

    private func applyStockKind(_ kind: StockPickerKind) {
        switch kind {
        case .verbatim:
            config.stock = .verbatimWidePrintable
        case .standard:
            config.stock = .standardPrintable
        case .sticker:
            config.stock = .fullFaceSticker
            config.includeBleed = true
        case .custom:
            config.stock = .custom(innerDiameterMm: customInnerMm, outerDiameterMm: customOuterMm)
        }
    }

    private func schedulePreviewRender(immediate: Bool) {
        renderTask?.cancel()
        let snapshot = config
        let projectSnapshot: DiscProject? = snapshot.sourceKind == .activeProject ? model.project : nil
        let framesSnapshot = importedFrames
        let options = ZoetropeDecalRenderer.RenderOptions(
            showFrameNumbers: showOverlays || previewMode == .staticGuides,
            showCutGuides: showOverlays || previewMode == .staticGuides,
            showDiscSilhouette: true
        )

        isRendering = true
        renderTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(35))
            }
            guard !Task.isCancelled else { return }
            let rendered = await Task.detached(priority: .userInitiated) {
                ZoetropeDecalRenderer.renderPreviewImage(
                    sizePx: 1024,
                    config: snapshot,
                    project: projectSnapshot,
                    importedFrames: framesSnapshot,
                    options: options
                )
            }.value
            guard !Task.isCancelled else { return }
            cachedPreview = rendered
            isRendering = false
        }
    }

    private func chooseImportedSequence() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.gif, .png, .jpeg, .webP, .heic, .tiff]
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        loadImportedURLs(panel.urls)
    }

    private func loadImportedURLs(_ urls: [URL]) {
        let cleanLabel = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) images"
        feedbackIsError = false
        feedbackMessage = "Decoding \(cleanLabel)…"
        Task {
            do {
                let decoded = try await Task.detached(priority: .userInitiated) {
                    urls.count == 1
                        ? try ZoetropeSequenceImporter.loadFrames(from: urls[0])
                        : try ZoetropeSequenceImporter.loadSequence(from: urls)
                }.value
                importedFrames = decoded
                importedSourceLabel = cleanLabel
                config.sourceKind = .importedSequence
                importRevision &+= 1
                feedbackIsError = false
                feedbackMessage = "Loaded \(decoded.count) RGBA frames from \(cleanLabel)"
            } catch {
                feedbackIsError = true
                feedbackMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func suggestedFilename(extension ext: String) -> String {
        let slug = config.title
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { acc, ch in
                if ch == "-" && acc.last == "-" { return }
                acc.append(ch)
            }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let base = slug.isEmpty ? "holodisc" : slug
        return "\(base)-zoetrope-\(Int(config.rpm.rounded()))rpm-\(config.clampedFrameCount)f.\(ext)"
    }

    private func exportPDF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = suggestedFilename(extension: "pdf")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let snapshot = config
        let projectSnapshot: DiscProject? = snapshot.sourceKind == .activeProject ? model.project : nil
        let framesSnapshot = importedFrames
        isExporting = true
        feedbackIsError = false
        feedbackMessage = "Generating 1:1 vector PDF…"
        Task {
            defer { isExporting = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try ZoetropeDecalRenderer.renderPDFData(
                        config: snapshot,
                        project: projectSnapshot,
                        importedFrames: framesSnapshot
                    )
                }.value
                try data.write(to: url, options: .atomic)
                feedbackIsError = false
                feedbackMessage = "Saved 1:1 PDF · \(url.lastPathComponent) (\(snapshot.paperSize.label) \(snapshot.sheetLayout.label))"
                model.status = "Exported Zoetrope 1:1 PDF: \(url.lastPathComponent)"
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                feedbackIsError = true
                feedbackMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func exportDirectDiscPNG() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = suggestedFilename(extension: "png")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let snapshot = config
        let projectSnapshot: DiscProject? = snapshot.sourceKind == .activeProject ? model.project : nil
        let framesSnapshot = importedFrames
        isExporting = true
        feedbackIsError = false
        feedbackMessage = "Rendering 600 DPI (2835×2835 px) PNG…"
        Task {
            defer { isExporting = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try ZoetropeDecalRenderer.renderDirectDiscPNGData(
                        config: snapshot,
                        project: projectSnapshot,
                        importedFrames: framesSnapshot
                    )
                }.value
                try data.write(to: url, options: .atomic)
                feedbackIsError = false
                feedbackMessage = "Saved 600 DPI PNG · \(url.lastPathComponent) (\(ZoetropeUnits.directDiscPixelSize)×\(ZoetropeUnits.directDiscPixelSize) px)"
                model.status = "Exported 600 DPI Zoetrope PNG: \(url.lastPathComponent)"
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                feedbackIsError = true
                feedbackMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func printDecalSheet() {
        let layout = ZoetropePrintSheetLayout.compute(for: config)
        let printView = ZoetropePrintSheetNSView(
            frame: layout.pageRectPoints,
            config: config,
            project: config.sourceKind == .activeProject ? model.project : nil,
            importedFrames: importedFrames
        )

        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.paperSize = config.paperSize.sizePoints
        printInfo.orientation = .portrait
        printInfo.scalingFactor = 1.0
        printInfo.horizontalPagination = .clip
        printInfo.verticalPagination = .clip
        printInfo.isHorizontallyCentered = true
        printInfo.isVerticallyCentered = true
        printInfo.topMargin = 0
        printInfo.bottomMargin = 0
        printInfo.leftMargin = 0
        printInfo.rightMargin = 0

        let op = NSPrintOperation(view: printView, printInfo: printInfo)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.jobTitle = "HoloDisc Zoetrope Decal (\(config.title))"

        if let window = NSApp.keyWindow {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            _ = op.run()
        }
        feedbackIsError = false
        feedbackMessage = "Opened 100%-scale print sheet (\(config.paperSize.label) · \(config.sheetLayout.label))"
    }
}

// MARK: - 12 o'clock Viewing Gate Shape

private struct ViewingGateWedgeShape: Shape {
    let innerFraction: CGFloat
    let outerFraction: CGFloat
    let spanDegrees: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let maxR = min(rect.width, rect.height) * 0.5
        let rIn = maxR * innerFraction
        let rOut = maxR * outerFraction
        let half = Angle(degrees: spanDegrees * 0.5)
        // SwiftUI Path angles: 0° = 3 o'clock, -90° = 12 o'clock.
        let start = Angle(degrees: -90) - half
        let end = Angle(degrees: -90) + half

        var path = Path()
        path.addArc(center: center, radius: rOut, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: center, radius: rIn, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

// MARK: - 1:1 NSView for macOS NSPrintOperation

/// Exact 1:1 Quartz-coordinate NSView (`isFlipped == false`) handed to `NSPrintOperation`
/// at `scalingFactor = 1.0` so macOS prints at exact `72 pt / 25.4 mm`.
private final class ZoetropePrintSheetNSView: NSView {
    private let config: ZoetropeDecalConfig
    private let project: DiscProject?
    private let importedFrames: [ZoetropeImportedFrame]

    init(frame: NSRect, config: ZoetropeDecalConfig, project: DiscProject?, importedFrames: [ZoetropeImportedFrame]) {
        self.config = config
        self.project = project
        self.importedFrames = importedFrames
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { false }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: 1)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ZoetropeDecalRenderer.drawPrintSheet(
            in: ctx,
            pageRect: bounds,
            config: config,
            project: project,
            importedFrames: importedFrames
        )
    }
}
