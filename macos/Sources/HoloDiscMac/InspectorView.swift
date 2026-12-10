import AppKit
import HoloDiscCore
import SwiftUI

/// Native trailing macOS inspector pane (hosted inside `.inspector(isPresented:)`).
/// Switches cleanly between context-aware Inspector controls and the AI Disc Designer.
struct InspectorView: View {
    @Bindable var model: StudioModel

    var body: some View {
        VStack(spacing: 0) {
            InspectorPanelSwitch(selection: $model.inspectorTab)
            Divider()
            switch model.inspectorTab {
            case .inspector:
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch model.mode {
                        case .design: DesignInspector(model: model)
                        case .animate: AnimateInspector(model: model)
                        case .mixtape: MixtapeInspector(model: model)
                        }
                    }
                    .padding(16)
                }
                .scrollIndicators(.automatic)
            case .agent:
                DesignAgentView(model: model)
            case .review:
                MultiAgentReviewView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Design Inspector

struct DesignInspector: View {
    @Bindable var model: StudioModel
    @State private var fontFamilies: [String] = NSFontManager.shared.availableFontFamilies

    var body: some View {
        if model.selectedLayerIDs.count > 1 {
            multiSelectionView(model.selectedLayers)
        } else if let id = model.selection, let layer = model.binding(for: id) {
            selectedLayerView(layer)
        } else {
            discSettingsView
        }
    }

    // MARK: Multi-Layer Selection

    @ViewBuilder
    private func multiSelectionView(_ layers: [DiscLayer]) -> some View {
        let anyVisible = layers.contains(where: \.isVisible)
        let hasNonCover = layers.contains { $0.kind == .curvedText3D || $0.fillMode != .cover }
        let orderedSelection = model.displayLayers.filter { model.isLayerSelected($0.id) }

        // 1-click breadcrumb back to Disc Settings
        Button {
            model.clearSelection()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                Text("Disc Settings")
                    .font(.system(size: 11.5, weight: .medium))
                Spacer()
                Text(model.project.renderStyle.creativeLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(Theme.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Return to Disc Settings & Hologram Style")

        // Multi-selection identity header
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 18)
            Text("\(layers.count) Layers Selected")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            InspectorIconButton(
                symbol: anyVisible ? "eye" : "eye.slash",
                help: anyVisible ? "Hide Selected Layers" : "Show Selected Layers"
            ) {
                model.toggleSelectionVisibility()
            }
            InspectorIconButton(symbol: "trash", help: "Delete Selected Layers (⌘⌫)") {
                model.deleteSelection()
            }
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { model.duplicateSelection() } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }
                .controlSize(.small)
                .help("Duplicate Selected Layers (⌘D)")

                if hasNonCover {
                    Button { model.mirrorSelection() } label: {
                        Label("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                    }
                    .controlSize(.small)
                    .help("Mirror Selected Layers (⌥⌘M)")

                    Button { model.snapSelectionToRing() } label: {
                        Label("Snap", systemImage: "scope")
                    }
                    .controlSize(.small)
                    .help("Snap Selected Layers to Nearest Guide Ring (⌥⌘R)")
                }
            }

            HStack(spacing: 6) {
                Button { model.moveSelection(by: 1) } label: {
                    Label("Bring Forward", systemImage: "square.3.layers.3d.top.filled")
                }
                .controlSize(.small)
                .disabled(!model.canMoveSelection(by: 1))
                .help("Bring Selected Layers Forward")

                Button { model.moveSelection(by: -1) } label: {
                    Label("Send Backward", systemImage: "square.3.layers.3d.bottom.filled")
                }
                .controlSize(.small)
                .disabled(!model.canMoveSelection(by: -1))
                .help("Send Selected Layers Backward")
            }
        }

        if model.project.renderStyle == .stereoParallax3D {
            Divider()
            InspectorSection("3D Depth") {
                let uniqueTints = Set(layers.map(\.spectralTint))
                let commonTint: LayerSpectralTint? = uniqueTints.count == 1 ? uniqueTints.first : nil
                HStack {
                    Text("Shimmer Tint")
                        .font(Theme.label)
                        .foregroundStyle(.primary)
                    Spacer()
                    Picker("Shimmer Tint", selection: Binding<LayerSpectralTint?>(
                        get: { commonTint },
                        set: { if let tint = $0 { model.setSpectralTintForSelection(tint) } }
                    )) {
                        if commonTint == nil {
                            Text("Mixed").tag(Optional<LayerSpectralTint>.none)
                        }
                        ForEach(LayerSpectralTint.allCases) { tint in
                            Text(tint.label).tag(Optional(tint))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: 148)
                }
                .help("Shifts diffraction color balance for all selected layers while keeping smooth 3D parallax")
            }
        }

        Divider()

        InspectorSection("Selected Layers") {
            VStack(spacing: 4) {
                ForEach(orderedSelection) { layer in
                    SelectedLayerCompactRow(
                        name: layer.name,
                        symbol: icon(layer),
                        isVisible: layer.isVisible
                    ) {
                        model.selectLayer(layer.id, modifiers: [])
                    }
                }
            }
        }
    }

    // MARK: Selected Layer

    @ViewBuilder
    private func selectedLayerView(_ layer: Binding<DiscLayer>) -> some View {
        // 1-click breadcrumb back to Disc Settings
        Button {
            model.clearSelection()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                Text("Disc Settings")
                    .font(.system(size: 11.5, weight: .medium))
                Spacer()
                Text(model.project.renderStyle.creativeLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(Theme.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Return to Disc Settings & Hologram Style")

        // Layer identity row
        HStack(spacing: 8) {
            Image(systemName: icon(layer.wrappedValue))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 18)
            TextField("Layer Name", text: layer.name)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .semibold))
            InspectorIconButton(
                symbol: layer.wrappedValue.isVisible ? "eye" : "eye.slash",
                help: layer.wrappedValue.isVisible ? "Hide Layer" : "Show Layer"
            ) {
                model.toggleVisibility(layer.wrappedValue.id)
            }
            InspectorIconButton(symbol: "trash", help: "Delete Layer (⌘⌫)") {
                model.deleteSelection()
            }
        }

        let isCover = layer.wrappedValue.kind != .curvedText3D && layer.wrappedValue.fillMode == .cover
        HStack(spacing: 6) {
            Button { model.duplicateSelection() } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            .controlSize(.small)
            .help("Duplicate Layer (⌘D)")

            if !isCover {
                Button { model.mirrorSelection() } label: {
                    Label("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                }
                .controlSize(.small)
                .help("Mirror Layer (⌥⌘M)")

                Button { model.snapSelectionToRing() } label: {
                    Label("Snap", systemImage: "scope")
                }
                .controlSize(.small)
                .help("Snap to Nearest Guide Ring (⌥⌘R)")
            }
        }

        Divider()

        if let spec = textSpec(layer) {
            InspectorSection("Text") {
                TextField("Curved text", text: spec.text)
                    .textFieldStyle(.roundedBorder)
                SegmentedRow(
                    title: "Arc Placement",
                    selection: Binding(
                        get: { layer.wrappedValue.textArc ?? .top },
                        set: { model.setTextArc(layer.wrappedValue.id, $0) }
                    ),
                    options: TextArcPlacement.allCases.map { ($0, $0.label) }
                )
                InstrumentSlider(label: "Font Size", value: spec.fontSizeMm, range: 2...12) {
                    String(format: "%.1f mm", $0)
                }
            }
            Divider()
        }

        InspectorSection("Placement") {
            if layer.wrappedValue.kind != .curvedText3D {
                SegmentedRow(
                    title: "Fill Mode",
                    selection: Binding(
                        get: { layer.wrappedValue.fillMode },
                        set: { model.setFillMode(layer.wrappedValue.id, $0) }
                    ),
                    options: LayerFillMode.allCases.map { ($0, $0.label) }
                )
                .help("Place on a specific ring or fill the full 116 mm disc")
            }
            if isCover {
                InstrumentSlider(label: "Zoom", value: layer.coverZoom, range: DiscLayer.coverZoomRange) {
                    String(format: "%.2f×", $0)
                }
                InstrumentSlider(label: "Rotation", value: layer.rotationDeg, range: -180...180) {
                    String(format: "%.0f°", $0)
                }
            } else {
                InstrumentSlider(
                    label: "Ring Radius",
                    value: layer.radiusMm,
                    range: layer.wrappedValue.kind == .curvedText3D ? 26...56 : 20...58
                ) {
                    String(format: "%.1f mm", $0)
                }
                InstrumentSlider(label: "Angle", value: layer.angleDeg, range: 0...360) {
                    String(format: "%.0f°", $0)
                }
                if layer.wrappedValue.kind != .curvedText3D {
                    InstrumentSlider(label: "Size", value: layer.scale, range: 2...48) {
                        String(format: "%.1f mm", $0)
                    }
                    InstrumentSlider(label: "Rotation", value: layer.rotationDeg, range: -180...180) {
                        String(format: "%.0f°", $0)
                    }
                }
            }
        }

        if model.project.renderStyle == .stereoParallax3D {
            Divider()
            InspectorSection("3D Depth") {
                if layer.wrappedValue.kind != .curvedText3D {
                    InstrumentSlider(label: "Depth Relief", value: layer.depthScale, range: DiscLayer.depthScaleRange) {
                        String(format: "%.2f×", $0)
                    }
                }
                InstrumentSlider(label: "Float Depth", value: layer.zOffsetMm, range: DiscLayer.zOffsetRange) {
                    String(format: "%+.1f mm", $0)
                }
                if model.project.stereoViewPreset == .continuousFullBand8 {
                    HStack {
                        Text("Shimmer Tint")
                            .font(Theme.label)
                            .foregroundStyle(.primary)
                        Spacer()
                        Picker("Shimmer Tint", selection: layer.spectralTint) {
                            ForEach(LayerSpectralTint.allCases) { tint in
                                Text(tint.label).tag(tint)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 148)
                    }
                    .help("Shifts diffraction color balance for this layer while keeping smooth 3D parallax")
                }
            }
        }

        if !isCover {
            Divider()
            symmetrySection(layer)
        }

        Divider()

        QuietDisclosure("Layer Details & Grating") {
            fineTune(layer)
            Divider()
            carrier(layer)
        }
    }

    @ViewBuilder
    private func symmetrySection(_ layer: Binding<DiscLayer>) -> some View {
        let current = layer.wrappedValue.symmetryMode
        InspectorSection("Symmetry") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(SymmetryMode.allCases) { mode in
                    SymmetryModeButton(mode: mode, selected: mode == current) {
                        model.setSymmetryMode(layer.wrappedValue.id, mode)
                    }
                }
            }
            if current.usesCount {
                HStack(spacing: 4) {
                    ForEach(current.countPresets, id: \.self) { n in
                        CountPresetPill(count: n, selected: layer.wrappedValue.repeatCount == n) {
                            model.setSymmetryCount(layer.wrappedValue.id, n)
                        }
                    }
                }
                let count = Binding<Int>(
                    get: { layer.wrappedValue.repeatCount },
                    set: { model.setSymmetryCount(layer.wrappedValue.id, $0) }
                )
                Stepper(value: count, in: current.countRange) {
                    HStack {
                        Text(current == .kaleidoscope ? "Folds" : "Copies")
                            .font(Theme.label)
                        Spacer()
                        Text(
                            current == .kaleidoscope
                                ? "\(layer.wrappedValue.repeatCount) folds (\(layer.wrappedValue.symmetryInstances.count))"
                                : "×\(layer.wrappedValue.repeatCount)"
                        )
                        .font(Theme.readout)
                        .foregroundStyle(.secondary)
                    }
                }
                .controlSize(.small)
                .help(current == .kaleidoscope ? "Mirror folds around the disc" : "Copies spaced evenly around 360°")
            }
        }
    }

    @ViewBuilder
    private func fineTune(_ layer: Binding<DiscLayer>) -> some View {
        if let spec = textSpec(layer) {
            let style = Binding<String>(
                get: { spec.wrappedValue.fontStyle ?? "" },
                set: { spec.wrappedValue.fontStyle = $0.isEmpty ? nil : $0 }
            )
            let autoSpan = Binding<Bool>(
                get: { spec.wrappedValue.arcSpanDeg == nil },
                set: { auto in
                    spec.wrappedValue.arcSpanDeg = auto ? nil
                        : min(340, max(20, CurvedText3D.autoArcSpanDeg(spec.wrappedValue, radiusMm: layer.wrappedValue.radiusMm)))
                }
            )
            HStack(spacing: 6) {
                Picker("Font", selection: spec.fontFamily) {
                    ForEach(fontFamilies, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                Picker("Style", selection: style) {
                    Text("Regular").tag("")
                    ForEach(["Bold", "Heavy", "Black", "Medium", "Light"], id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 92)
            }
            .controlSize(.small)
            InstrumentSlider(label: "Tracking", value: spec.trackingEm, range: -0.1...0.6) {
                String(format: "%.2f em", $0)
            }
            InstrumentSlider(label: "Curvature", value: layer.curveStrength, range: 0...1) {
                String(format: "%.0f%%", $0 * 100)
            }
            InstrumentSlider(label: "Extrusion", value: spec.extrusionDepthMm, range: 0.2...6) {
                String(format: "%.1f mm", $0)
            }
            if model.project.renderStyle != .stereoParallax3D {
                InstrumentSlider(label: "Float Depth", value: layer.zOffsetMm, range: DiscLayer.zOffsetRange) {
                    String(format: "%+.1f mm", $0)
                }
            }
            Toggle("Auto Arc Span", isOn: autoSpan)
                .toggleStyle(.checkbox)
                .font(Theme.label)
            if !autoSpan.wrappedValue {
                InstrumentSlider(
                    label: "Arc Span",
                    value: Binding(get: { spec.wrappedValue.arcSpanDeg ?? 120 }, set: { spec.wrappedValue.arcSpanDeg = $0 }),
                    range: 20...340
                ) {
                    String(format: "%.0f°", $0)
                }
            }
        } else {
            if model.project.renderStyle != .stereoParallax3D {
                InstrumentSlider(label: "Depth Relief", value: layer.depthScale, range: DiscLayer.depthScaleRange) {
                    String(format: "%.2f×", $0)
                }
                InstrumentSlider(label: "Float Depth", value: layer.zOffsetMm, range: DiscLayer.zOffsetRange) {
                    String(format: "%+.1f mm", $0)
                }
            }
            if layer.wrappedValue.kind == .model3D {
                InstrumentSlider(label: "3D Yaw", value: layer.yaw3DDeg, range: -180...180) {
                    String(format: "%.0f°", $0)
                }
                InstrumentSlider(label: "3D Pitch", value: layer.pitch3DDeg, range: -90...90) {
                    String(format: "%.0f°", $0)
                }
                InstrumentSlider(label: "3D Roll", value: layer.roll3DDeg, range: -180...180) {
                    String(format: "%.0f°", $0)
                }
            }
            if layer.wrappedValue.fillMode == .ring {
                Toggle("Curve Around Disc", isOn: layer.curveAroundDisc)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(Theme.label)
                if layer.wrappedValue.curveAroundDisc {
                    InstrumentSlider(label: "Curvature", value: layer.curveStrength, range: 0...1) {
                        String(format: "%.0f%%", $0 * 100)
                    }
                }
            }
            if let relief = relief(layer) {
                InstrumentSlider(label: "Relief Threshold", value: relief.threshold, range: 0.05...0.95) {
                    String(format: "%.2f", $0)
                }
                InstrumentSlider(label: "Relief Height", value: relief.reliefHeight, range: 0.02...0.8) {
                    String(format: "%.2f", $0)
                }
                Toggle("Invert Polarity", isOn: relief.invert)
                    .toggleStyle(.checkbox)
                    .font(Theme.label)
            }
        }
    }

    @ViewBuilder
    private func carrier(_ layer: Binding<DiscLayer>) -> some View {
        if model.project.renderStyle == .stereoParallax3D {
            VStack(alignment: .leading, spacing: 6) {
                if let preset = model.project.stereoViewPreset {
                    Readout(label: "Carriers", value: preset.carrierSummary)
                    Readout(label: "Dark Field", value: "\(preset.darkFieldSummary) (auto)")
                } else {
                    Readout(label: "Carriers", value: "Legacy 5-View FISTA")
                    Readout(label: "Dark Field", value: "TIR dark filler")
                }
                Text("Per-layer grating periods are tuned automatically in 3D Stereo mode.")
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            let cell = solveGratingCell(targetPeriodUm: layer.wrappedValue.carrierPeriodUm, brilliance: 1)
            let lobes = lobeGeometry(lightElevationDeg: model.project.lightElevationDeg, periodUm: cell.carrier.periodUm)
            VStack(alignment: .leading, spacing: 6) {
                InstrumentSlider(label: "Carrier Period", value: layer.carrierPeriodUm, range: 0.5...1.4) {
                    String(format: "%.3f µm", $0)
                }
                Readout(label: "Q Carrier", value: "\(cell.carrier.label) · \(String(format: "%.4f µm", cell.carrier.periodUm))")
                Readout(label: "Dark Filler", value: cell.filler.label)
                Readout(label: "+1 Order", value: lobes.plusOneDeg.map { String(format: "%.1f°", $0) } ?? "TIR trapped")
                Readout(label: "±1 Separation", value: lobes.twinSeparationDeg.map { String(format: "%.1f°", $0) } ?? "—")
            }
        }
    }

    // MARK: Disc Settings (Nothing Selected)

    private var discSettingsView: some View {
        let style = model.project.renderStyle
        return VStack(alignment: .leading, spacing: 20) {
            InspectorSection("Disc") {
                TextField("Disc title", text: $model.project.title)
                    .textFieldStyle(.roundedBorder)
                    .help("Volume label burned onto the disc")

                HStack(spacing: 12) {
                    Label("\(model.project.layers.count) layer\(model.project.layers.count == 1 ? "" : "s")",
                          systemImage: "square.3.layers.3d")
                    if model.project.mediaBytes > 0 {
                        Label(formatBytes(model.project.mediaBytes), systemImage: "folder")
                    }
                }
                .font(Theme.caption)
                .foregroundStyle(.secondary)
            }

            Divider()

            InspectorSection("Disc Style") {
                SegmentedRow(
                    title: "Disc Style",
                    selection: Binding(
                        get: { model.project.renderStyle },
                        set: { model.setRenderStyle($0) }
                    ),
                    options: HologramRenderStyle.creativeOrder.map { ($0, $0.creativeLabel) }
                )

                Text(style.creativeDescription)
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if style == .stereoParallax3D {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "eyeglasses")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.top, 1)
                        Text(model.project.viewingInstruction)
                            .font(Theme.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studioGroupSurface(cornerRadius: 8)
                }
            }

            Divider()

            opticalPhysicsDisclosure
        }
    }

    /// All optical metrology, carrier preset, projection math, shear calibration,
    /// lighting angles, and radial disc map tucked cleanly into one collapsible disclosure.
    private var opticalPhysicsDisclosure: some View {
        let style = model.project.renderStyle
        let activePreset = model.project.stereoViewPreset
        let projectionChoice = StereoProjectionChoice(mode: model.project.stereoProjectionMode)
        let sectorCount: Int = {
            if case .sectorUpright(let n) = model.project.stereoProjectionMode { return max(1, n) }
            return 6
        }()
        let viewsBinding = Binding<Double>(
            get: { Double(model.project.views) },
            set: { model.project.views = Int($0.rounded()) }
        )
        let elevation = Binding<Double>(
            get: { model.project.lightElevationDeg },
            set: {
                model.project.lightElevationDeg = $0
                model.render.lightElevationDeg = $0
            }
        )
        let azimuth = Binding<Double>(
            get: { model.project.lightAzimuthDeg },
            set: {
                model.project.lightAzimuthDeg = $0
                model.render.lightAzimuthDeg = $0
            }
        )
        let shearBinding = Binding<Double>(
            get: { model.project.spiralShearTrimDeg },
            set: { model.setSpiralShearTrimDeg($0) }
        )
        let map = model.project.radialMap()
        let showViews = style != .stereoParallax3D && model.project.animation.mode != .tiltFlipbook

        return QuietDisclosure("Optical Physics & Calibration") {
            if style == .stereoParallax3D {
                FieldGroup("Stereo Carrier Preset") {
                    SegmentedRow<StereoViewPreset?>(
                        title: "Stereo Carrier Preset",
                        selection: Binding(
                            get: { activePreset },
                            set: { if let preset = $0 { model.setStereoViewPreset(preset) } }
                        ),
                        options: StereoViewPreset.allCases.map { preset in
                            let short: String = switch preset {
                            case .continuousFullBand8: "Smooth 8"
                            case .ultraBrightPair: "2-View"
                            case .balancedStereo4: "4-View"
                            case .narrowband8: "532 nm"
                            }
                            return (preset, short)
                        }
                    )
                }

                FieldGroup("Stereo Projection") {
                    SegmentedRow(
                        title: "Stereo Projection",
                        selection: Binding(
                            get: { projectionChoice },
                            set: { model.setStereoProjectionMode($0.mode(sectorCount: sectorCount)) }
                        ),
                        options: StereoProjectionChoice.allCases.map {
                            ($0, $0.label(sectorCount: sectorCount))
                        }
                    )
                }

                if let preset = activePreset {
                    Readout(label: "Carriers", value: "\(preset.carrierSummary) · \(preset.darkFieldSummary)")
                } else {
                    Readout(label: "Carriers", value: "Legacy 5-View 1-7PP")
                }
                Divider()
            }

            if showViews {
                InstrumentSlider(label: "Parallax Views", value: viewsBinding, range: 8...36, step: 1) {
                    "\(Int($0))"
                }
            }

            InstrumentSlider(label: "Light Elevation", value: elevation, range: 5...85) {
                String(format: "%.0f°", $0)
            }
            InstrumentSlider(label: "Light Azimuth", value: azimuth, range: 0...360) {
                String(format: "%.0f°", $0)
            }

            HStack(spacing: 14) {
                Toggle("Twin ±1 Orders", isOn: $model.render.twinOrders).toggleStyle(.checkbox)
                Toggle("DVD Glare", isOn: $model.render.dvdGlare).toggleStyle(.checkbox)
            }
            .font(Theme.label)

            Divider()

            FieldGroup("Media Stock & Spiral Shear") {
                Picker("Media Stock", selection: Binding(
                    get: { model.project.mediaPreset },
                    set: { model.setMediaPreset($0) }
                )) {
                    ForEach(BluRayMediaPreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                InstrumentSlider(label: "Spiral Shear Trim", value: shearBinding, range: -45...45, step: 1) {
                    let v = Int($0.rounded())
                    return v > 0 ? "+\(v)°" : "\(v)°"
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Readout(label: "TIR Dark-Field", value: String(format: "%.1f%%", model.field.darkFieldRatio * 100))
                Readout(label: "Active Radii", value: String(format: "%.0f–%.0f mm", model.field.rMinMm, model.field.rMaxMm))
                Readout(label: "Clusters", value: "\(map.totalClusters) · \(formatBytes(Int64(map.totalClusters) * 65536))")
                Readout(
                    label: "Hologram Band",
                    value: String(format: "%.1f–%.1f mm", map.hologramRadiusMm.lowerBound, map.hologramRadiusMm.upperBound)
                )
                Readout(label: "PSN / LBA 0", value: String(format: "0x%08X", BD.firstLayer0PSN))
                Readout(label: "Track Pitch", value: String(format: "%.3f µm", BD.trackPitchUm))
            }

            RadialDiscMapView(map: map, compact: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioGroupSurface(cornerRadius: 8)
        }
    }

    // MARK: Helpers

    private func icon(_ layer: DiscLayer) -> String {
        switch layer.kind {
        case .model3D: "cube"
        case .design2D: model.project.animation.flipbook?.layerID == layer.id ? "film" : "photo"
        case .curvedText3D: "textformat"
        }
    }

    private func textSpec(_ layer: Binding<DiscLayer>) -> Binding<CurvedTextSpec>? {
        guard layer.wrappedValue.textSpec != nil else { return nil }
        return Binding(
            get: { layer.wrappedValue.textSpec ?? CurvedTextSpec(text: "") },
            set: { spec in
                var updated = layer.wrappedValue
                updated.content = .curvedText3D(spec)
                updated.name = spec.text.isEmpty ? "Curved Text" : spec.text
                layer.wrappedValue = updated
            }
        )
    }

    private func relief(_ layer: Binding<DiscLayer>) -> Binding<ReliefSettings>? {
        guard case .design2D(let bitmap, _) = layer.wrappedValue.content else { return nil }
        return Binding(
            get: {
                if case .design2D(_, let s) = layer.wrappedValue.content { return s }
                return ReliefSettings()
            },
            set: { layer.wrappedValue.content = .design2D(bitmap, $0) }
        )
    }
}

// MARK: - Animate Inspector

struct AnimateInspector: View {
    @Bindable var model: StudioModel

    var body: some View {
        let anim = $model.discAnimation
        InspectorSection("Animation") {
            SegmentedRow(
                title: "Animation Mode",
                selection: anim.mode,
                options: DiscAnimationMode.allCases.map { ($0, $0.label) }
            )
            Text(modeCaption)
                .font(Theme.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.project.renderStyle == .stereoParallax3D && model.project.animation.mode != .static3D {
                NativeBanner(
                    text: "Tilt animation overrides straight-on 3D Stereo. Switch back to Static 3D for binocular depth.",
                    symbol: "info.circle.fill",
                    tone: .warn
                )
            }
        }

        if model.project.animation.mode != .static3D {
            Divider()
            InspectorSection("Motion") {
                if let book = model.project.animation.flipbook {
                    HStack {
                        StatusPill(text: "\(book.name) · \(book.frames.count) frames", symbol: "film", tone: .accent)
                        Spacer()
                        Button("Clear") { model.clearFlipbook() }
                            .controlSize(.small)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(MotionPreset.allCases) { preset in
                            ChipButton(
                                title: preset.label,
                                symbol: preset.symbol,
                                selected: model.project.animation.preset == preset
                            ) {
                                model.checkpoint()
                                model.project.animation.preset = preset
                            }
                        }
                    }
                    Stepper(value: anim.frameCount, in: DiscAnimation.frameRange) {
                        HStack {
                            Text("Frames").font(Theme.label)
                            Spacer()
                            Text("\(model.project.animation.frameCount)")
                                .font(Theme.readout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .controlSize(.small)
                }

                Button { model.chooseFlipbook() } label: {
                    Label("Import GIF or Frame Sequence…", systemImage: "film.stack")
                }
                .controlSize(.small)
                .help("Animated .gif, or several .png / .jpg frames (sorted by filename)")
            }
        }

        if model.project.animation.mode == .tiltFlipbook {
            Divider()
            InspectorSection("Frame Clarity") { clarity }
        }

        Divider()
        QuietDisclosure("Optical Solver Details") { technical }
    }

    private var modeCaption: String {
        switch model.project.animation.mode {
        case .static3D: "Classic parallax: the scene shifts in depth as the disc turns under a lamp."
        case .tiltFlipbook: "Frames play left to right as you tilt the disc between −25° and +25° under one light."
        case .turntable: "Keyframes are laid around the clock face and replay as the disc spins."
        }
    }

    @ViewBuilder private var clarity: some View {
        let light = model.project.animation.illuminant
        if let report = model.separation {
            HStack(alignment: .firstTextBaseline) {
                Text("\(report.percent)%")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(report.isClean ? Theme.ok : Theme.warn)
                Text("separation")
                    .font(Theme.label)
                    .foregroundStyle(.secondary)
                Spacer()
                StatusPill(text: report.badge, tone: report.isClean ? .ok : .warn)
            }
        } else {
            ProgressView().controlSize(.small)
        }
        let clean = model.cleanFrames[light] ?? light.cleanFrames.upperBound
        Text("\(light.label): clean up to \(clean) frames. " + advice(light))
            .font(Theme.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if model.project.animation.resolvedFrameCount > clean {
            Button("Use \(clean) Frames") {
                model.checkpoint()
                model.project.animation.frameCount = clean
            }
            .controlSize(.small)
            .disabled(model.project.animation.flipbook != nil)
        }
    }

    private func advice(_ light: Illuminant) -> String {
        switch light {
        case .whiteFlashlight: "Broadband light illuminates each grating over a wide angle, so frames blend past ~6."
        case .phoneLED: "Phone LED phosphor peaks sharpen frame transitions slightly over plain white light."
        case .narrowband532: "A narrowband green source isolates each grating sharply, keeping 12–16 frames crisp."
        }
    }

    @ViewBuilder private var technical: some View {
        let book = GratingCodebook.bdr
        Readout(label: "Codebook", value: "1-7PP 4T–16T · \(book.entries.count) gratings")
        Readout(label: "Periods", value: String(format: "%.3f–%.3f µm", book.periodRangeUm.lowerBound, book.periodRangeUm.upperBound))
        Readout(label: "Tilt Poses", value: "\(TiltResponseModel.poseCount) · −25°…+25°")
        Readout(label: "Lamp Offset", value: String(format: "%.0f°", TiltResponseModel.lampOffsetDeg))
        Readout(label: "Solver", value: "FISTA · w ≥ 0, Σw ≤ 1")
        Readout(label: "Band-Limit", value: "Zwicker Gaussian")
        if let anim = model.field.animation {
            Readout(label: "Patterns Solved", value: "\(anim.patternWeights.count - 1)")
            Readout(label: "Brightness", value: String(format: "%.0f%%", anim.separation.brightness * 100))
        }
    }
}

// MARK: - Mixtape Inspector

struct MixtapeInspector: View {
    @Bindable var model: StudioModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let account = model.account
        let studio = model.mixtape
        InspectorSection("Disc Media") {
            HStack {
                Label(
                    "\(model.project.mediaFiles.count) file\(model.project.mediaFiles.count == 1 ? "" : "s") · \(formatBytes(model.project.mediaBytes))",
                    systemImage: "folder"
                )
                .font(Theme.caption)
                .foregroundStyle(.secondary)
                Spacer()
                Button("Add Files…") { model.chooseMedia(for: nil) }
                    .controlSize(.small)
            }

            FieldGroup("Band Position") {
                SegmentedRow(
                    title: "Band Position",
                    selection: Binding(
                        get: { model.project.mediaPosition },
                        set: { model.setMediaPosition($0) }
                    ),
                    options: MediaPosition.allCases.map { ($0, $0.label) }
                )
            }

            if model.project.mediaFiles.isEmpty {
                Text("Drop audio, video, artwork, or 3D files anywhere on the canvas to burn a playable hybrid disc.")
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 4) {
                    ForEach(model.project.mediaFiles) { file in
                        HStack(spacing: 8) {
                            Image(systemName: "doc")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.media)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.discPath)
                                    .font(Theme.label)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(formatBytes(file.sizeBytes))
                                    .font(Theme.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            InspectorIconButton(symbol: "xmark", help: "Remove \(file.discPath)") {
                                model.removeMedia(file.id)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .studioGroupSurface(cornerRadius: 8)
                    }
                }
            }
        }

        Divider()

        InspectorSection("Mixtape Curator") {
            let canCurate = account.connected || !model.subscriptions.connectedProviders.isEmpty
            if !canCurate {
                Text("Connect an agent to generate a themed disc — title, rim text, liner notes, and crate ideas.")
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button { model.showOnboardingSheet = true } label: {
                        Label("Connect Agents…", systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .controlSize(.small)

                    Button("Settings") { openSettings() }
                        .controlSize(.small)
                }
                if let error = account.error {
                    Text(error).font(Theme.caption).foregroundStyle(Theme.warn)
                }
            }

            TextEditor(text: Bindable(studio).prompt)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 76)
                .studioGroupSurface(cornerRadius: 8)
                .accessibilityLabel("Mixtape prompt")

            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(MixtapeCurator.starterThemes, id: \.self) { theme in
                        ChipButton(
                            title: String(theme.split(separator: "—").first ?? Substring(theme))
                                .trimmingCharacters(in: .whitespaces)
                        ) {
                            studio.prompt = theme
                        }
                    }
                }
            }
            .scrollIndicators(.never)

            Button { studio.curate(account: account, subscriptions: model.subscriptions) } label: {
                HStack(spacing: 6) {
                    if studio.busy { ProgressView().controlSize(.small) }
                    Text(studio.busy ? "Curating… \(studio.streamedCharacters) chars" : "Curate Mixtape")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(!canCurate || studio.busy || studio.prompt.trimmingCharacters(in: .whitespaces).isEmpty)

            if let error = studio.error {
                Text(error).font(Theme.caption).foregroundStyle(Theme.warn)
            }
        }

        if let bp = studio.blueprint {
            BlueprintCards(model: model, blueprint: bp)
        }
    }
}

struct BlueprintCards: View {
    @Bindable var model: StudioModel
    let blueprint: MixtapeBlueprint

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text(blueprint.volumeName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                if !blueprint.subtitle.isEmpty {
                    Text(blueprint.subtitle).font(Theme.caption).foregroundStyle(.secondary)
                }
                Divider()
                Label(blueprint.topArcText, systemImage: "arrow.up.circle").font(Theme.label)
                Label(blueprint.bottomArcText, systemImage: "arrow.down.circle").font(Theme.label)
                Label(
                    "\(blueprint.recommendedAnimation.motion.label) · \(blueprint.recommendedAnimation.frames) frames",
                    systemImage: blueprint.recommendedAnimation.motion.symbol
                )
                .font(Theme.label)
                Button { model.applyBlueprint(blueprint) } label: {
                    Text("Apply to Disc").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGroupSurface(cornerRadius: 10)

            VStack(alignment: .leading, spacing: 8) {
                Text("Centerpiece")
                    .font(Theme.subsectionHeader)
                    .foregroundStyle(.secondary)
                Text(blueprint.hero3DPrompt)
                    .font(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button { model.generateCenterpiece(prompt: blueprint.hero3DPrompt) } label: {
                        Label("Generate with Meshy", systemImage: "sparkles")
                    }
                    .controlSize(.small)
                    .disabled(blueprint.hero3DPrompt.isEmpty || model.meshy.isWorking)
                    Spacer()
                    Button { model.addShape(blueprint.centerShape) } label: {
                        Label(blueprint.centerShape.label, systemImage: blueprint.centerShape.symbol)
                    }
                    .controlSize(.small)
                    .help("Use the parametric shape instead")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGroupSurface(cornerRadius: 10)

            if !blueprint.tracklistText.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tracklist")
                        .font(Theme.subsectionHeader)
                        .foregroundStyle(.secondary)
                    Text(blueprint.tracklistText)
                        .font(Theme.monoSmall)
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioGroupSurface(cornerRadius: 10)
            }

            ForEach(blueprint.mediaCrates) { crate in
                if !crate.items.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(
                            "/\(crate.crate?.folder ?? crate.folder.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/",
                            systemImage: crate.crate?.symbol ?? "folder"
                        )
                        .font(Theme.subsectionHeader)
                        .foregroundStyle(Theme.media)
                        ForEach(crate.items.prefix(4)) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(Theme.label)
                                if !item.detail.isEmpty {
                                    Text(item.detail).font(Theme.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studioGroupSurface(cornerRadius: 10)
                }
            }
        }
    }
}

// MARK: - Compact Native Inspector Controls

private struct SelectedLayerCompactRow: View {
    let name: String
    let symbol: String
    let isVisible: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isVisible ? Theme.accent : Theme.textFaint)
                    .frame(width: 16)
                Text(name)
                    .font(Theme.label)
                    .foregroundStyle(isVisible ? .primary : Theme.textFaint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if !isVisible {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textFaint)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                hovered ? Theme.surfaceHover : Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.hairlineSubtle, lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Select only \(name)")
    }
}

private struct InspectorIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 24, height: 24)
                .background(hovered ? Theme.surfaceHover : .clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovered ? .primary : .secondary)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private enum StereoProjectionChoice: String, CaseIterable, Hashable {
    case uprightTopArc, sectorUpright, tangential

    init(mode: StereoProjectionMode) {
        switch mode {
        case .uprightTopArc: self = .uprightTopArc
        case .sectorUpright: self = .sectorUpright
        case .tangential: self = .tangential
        }
    }

    func mode(sectorCount: Int) -> StereoProjectionMode {
        switch self {
        case .uprightTopArc: .uprightTopArc
        case .sectorUpright: .sectorUpright(sectorCount: max(1, sectorCount))
        case .tangential: .tangential
        }
    }

    func label(sectorCount: Int) -> String {
        switch self {
        case .uprightTopArc: "Top Arc"
        case .sectorUpright: "\(max(1, sectorCount))-Sector"
        case .tangential: "Tangential"
        }
    }
}

private struct SymmetryModeButton: View {
    let mode: SymmetryMode
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    private var isActiveAccent: Bool { selected && mode != .none }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                Text(mode.shortLabel)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(
                isActiveAccent ? Theme.accent
                : (selected ? .primary : (hovered ? .primary : .secondary))
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                isActiveAccent ? Theme.accent.opacity(0.18)
                : (selected ? Color.white.opacity(0.14) : (hovered ? Theme.surfaceHover : Theme.surfaceElevated)),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isActiveAccent ? Theme.accent.opacity(0.55)
                        : (selected ? Color.white.opacity(0.24) : Theme.hairlineSubtle),
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(mode.label)
        .accessibilityLabel(mode.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct CountPresetPill: View {
    let count: Int
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text("\(count)")
                .font(.system(size: 11, weight: selected ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(selected ? Color.black.opacity(0.92) : (hovered ? .primary : .secondary))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                    selected ? Theme.accent : (hovered ? Theme.surfaceHover : Theme.surfaceElevated),
                    in: Capsule()
                )
                .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.hairlineSubtle, lineWidth: 0.75))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
