import AppKit
import HoloDiscCore
import MetalKit
import SwiftUI
import UniformTypeIdentifiers

/// `MTKView` turning mouse input into select / polar-drag, orbit, lamp and zoom.
final class BenchMTKView: MTKView {
    enum Gesture { case none, orbit, lamp, layer }

    /// Returns true when the press lands on a layer (starts a polar drag).
    var onPress: ((SIMD2<Double>, Float) -> Bool)?
    var onLayerDrag: ((SIMD2<Double>, Float) -> Void)?
    var onLayerDragEnd: (() -> Void)?
    var onClickEmpty: (() -> Void)?
    var onOrbit: ((CGFloat, CGFloat) -> Void)?
    var onLamp: ((CGFloat, CGFloat) -> Void)?
    var onLampEnd: (() -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var onDelete: (() -> Void)?
    var onDropTargeted: ((Bool) -> Void)?
    var onDropFiles: (([URL]) -> Void)?
    private var gesture = Gesture.none
    private var moved = false
    private var dragSessionAccepted = false

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Native AppKit Drag-and-Drop (Zero SwiftUI Hover Overhead)

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let accepted = sender.draggingPasteboard.types?.contains(.fileURL) == true
        dragSessionAccepted = accepted
        if accepted { onDropTargeted?(true) }
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dragSessionAccepted ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if dragSessionAccepted {
            dragSessionAccepted = false
            onDropTargeted?(false)
        }
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        if dragSessionAccepted {
            dragSessionAccepted = false
            onDropTargeted?(false)
        }
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dragSessionAccepted = false
        onDropTargeted?(false)
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return false }
        onDropFiles?(urls)
        return true
    }

    private func normalized(_ event: NSEvent) -> SIMD2<Double> {
        let p = convert(event.locationInWindow, from: nil)
        return SIMD2(Double(p.x / max(bounds.width, 1)), Double(1 - p.y / max(bounds.height, 1)))
    }

    private var aspect: Float { Float(max(bounds.width, 1) / max(bounds.height, 1)) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        moved = false
        if event.modifierFlags.contains(.option) {
            gesture = .lamp
        } else if onPress?(normalized(event), aspect) == true {
            gesture = .layer
            NSCursor.closedHand.push()
        } else {
            gesture = .orbit
        }
    }

    override func mouseDragged(with event: NSEvent) {
        moved = true
        switch gesture {
        case .lamp: onLamp?(event.deltaX, event.deltaY)
        case .layer: onLayerDrag?(normalized(event), aspect)
        case .orbit, .none: onOrbit?(event.deltaX, event.deltaY)
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch gesture {
        case .lamp: onLampEnd?()
        case .layer:
            NSCursor.pop()
            onLayerDragEnd?()
        case .orbit: if !moved { onClickEmpty?() }
        case .none: break
        }
        gesture = .none
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onDelete?() } else { super.keyDown(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        onZoom?(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.6 : 6))
    }

    override func magnify(with event: NSEvent) {
        onZoom?(event.magnification * 160)
    }
}

/// Isolated drag-target state so entering/leaving the drop zone never invalidates `DiscCanvas` or `MTKView`.
@MainActor
@Observable
final class CanvasDropState {
    var isTargeted = false
}

/// Metal optical bench: spectral BD-R disc + shaded 3-D overlay.
struct MetalDiscView: NSViewRepresentable {
    @Bindable var model: StudioModel
    var dropState: CanvasDropState

    func makeCoordinator() -> Coordinator { Coordinator(model: model, dropState: dropState) }

    func makeNSView(context: Context) -> BenchMTKView {
        let view = BenchMTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = 4
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.layer?.isOpaque = false
        view.preferredFramesPerSecond = 60
        view.registerForDraggedTypes([.fileURL])
        view.setAccessibilityLabel("120 mm hologram disc canvas")
        view.setAccessibilityHelp("Click a layer to select it, drag to move it around the disc, drag empty space to orbit.")
        let coordinator = context.coordinator
        if let device = view.device {
            do {
                coordinator.renderer = try DiscRenderer(device: device, sampleCount: 4)
            } catch {
                model.fail(error)
            }
        }
        view.delegate = coordinator
        view.onPress = { v, aspect in coordinator.model.beginDiscPress(view: v, aspect: aspect) }
        view.onLayerDrag = { v, aspect in coordinator.model.dragDisc(view: v, aspect: aspect) }
        view.onLayerDragEnd = { coordinator.model.endDiscDrag() }
        view.onClickEmpty = { coordinator.model.clickEmptyDisc() }
        view.onDelete = { if coordinator.model.mode == .design { coordinator.model.deleteSelection() } }
        view.onDropTargeted = { targeted in
            if coordinator.dropState.isTargeted != targeted {
                coordinator.dropState.isTargeted = targeted
            }
        }
        view.onDropFiles = { urls in
            coordinator.model.importFiles(urls)
        }
        view.onOrbit = { dx, dy in
            let axisLock = coordinator.model.cameraAxisLock
            if axisLock == .free || axisLock == .horizontalOnly {
                coordinator.model.render.cameraYawDeg -= Double(dx) * 0.4
            }
            if axisLock == .free || axisLock == .verticalOnly {
                coordinator.model.render.cameraPitchDeg = min(89, max(8, coordinator.model.render.cameraPitchDeg + Double(dy) * 0.3))
            }
        }
        view.onLamp = { dx, dy in
            coordinator.model.render.lightAzimuthDeg = (coordinator.model.render.lightAzimuthDeg - Double(dx) * 0.5 + 360)
                .truncatingRemainder(dividingBy: 360)
            coordinator.model.render.lightElevationDeg = min(85, max(5, coordinator.model.render.lightElevationDeg - Double(dy) * 0.3))
        }
        view.onLampEnd = { coordinator.model.commitLamp() }
        view.onZoom = { delta in
            coordinator.model.render.cameraDistanceMm = min(520, max(80, coordinator.model.render.cameraDistanceMm - Double(delta)))
        }
        return view
    }

    func updateNSView(_ view: BenchMTKView, context: Context) {
        context.coordinator.model = model
        context.coordinator.dropState = dropState
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        var model: StudioModel
        var dropState: CanvasDropState
        var renderer: DiscRenderer?
        private var uploadedMeshVersion = -1
        private var uploadedFieldVersion = -1
        private var uploadedTilt = Double.nan
        private var uploadedFrame = -1
        private var lastTime = CACurrentMediaTime()
        private var rockPhase = 0.0

        init(model: StudioModel, dropState: CanvasDropState) {
            self.model = model
            self.dropState = dropState
        }

        nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        nonisolated func draw(in view: MTKView) {
            MainActor.assumeIsolated { render(view) }
        }

        private func render(_ view: MTKView) {
            guard let renderer, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let buffer = renderer.queue.makeCommandBuffer(),
                  let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            let now = CACurrentMediaTime()
            let dt = now - lastTime
            lastTime = now
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if model.spinning && !reduceMotion {
                model.render.spinDeg = (model.render.spinDeg + dt * 18).truncatingRemainder(dividingBy: 360)
            }
            if model.rocking && model.mode == .animate {
                rockPhase += dt * (reduceMotion ? 0.25 : 0.9)
                model.render.tiltDeg = 25 * sin(rockPhase)
            }
            let tiltFlipbook = model.mode == .animate && model.field.animation?.mode == .tiltFlipbook
            let stereoParallax = model.mode == .design
                && model.project.renderStyle == .stereoParallax3D
                && model.project.animation.mode == .static3D
                && model.field.animation != nil
            let evaluateTilt = tiltFlipbook || stereoParallax
            let effectiveTilt: Double = {
                if tiltFlipbook { return model.render.tiltDeg }
                let angles = model.stereoEyeAngles
                switch model.stereoEyePreview {
                case .left:
                    return angles.left
                case .right:
                    return angles.right
                case .center:
                    // Combine explicit tilt with horizontal camera orbit around default yaw (-90°).
                    let yawDelta = wrapCentered(model.render.cameraYawDeg + 90.0, 360.0)
                    let combined = angles.center + model.render.tiltDeg + yawDelta * 0.5
                    return min(TiltResponseModel.tiltRangeDeg.upperBound,
                               max(TiltResponseModel.tiltRangeDeg.lowerBound, combined))
                }
            }()
            // Field (texture) and overlay mesh upload independently: dragging a
            // layer re-uploads only the mesh; field refinements only the texture.
            let fieldChanged = uploadedFieldVersion != model.fieldVersion
            if fieldChanged || (evaluateTilt && abs(effectiveTilt - uploadedTilt) > 0.35)
                || (!evaluateTilt && !uploadedTilt.isNaN) {
                renderer.updateField(evaluateTilt ? model.field.evaluated(atTiltDeg: effectiveTilt) : model.field)
                uploadedTilt = evaluateTilt ? effectiveTilt : .nan
            }
            let frame = tiltFlipbook && !model.framePreviews.isEmpty ? min(model.currentFrameIndex, model.framePreviews.count - 1) : -1
            if uploadedMeshVersion != model.meshVersion || frame != uploadedFrame || (frame >= 0 && fieldChanged) {
                renderer.updateMesh(frame >= 0 ? model.framePreviews[frame] : model.preview)
                uploadedFrame = frame
            }
            uploadedMeshVersion = model.meshVersion
            uploadedFieldVersion = model.fieldVersion
            var settings = model.render
            settings.time = now
            renderer.settings = settings
            let size = view.drawableSize
            renderer.encode(encoder, aspect: Float(max(size.width, 1) / max(size.height, 1)))
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }
    }
}

// MARK: - Full-Bleed Optical Stage

/// Edge-to-edge Metal optical stage: deep obsidian studio lighting behind the live BD-R disc,
/// transient top-left activity toast only during work, and a clean floating Liquid Glass studio bar.
struct DiscCanvas: View {
    @Bindable var model: StudioModel
    @State private var dropState = CanvasDropState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Full-bleed stage extending cleanly beneath the unified translucent macOS toolbar.
            ZStack {
                Theme.studioBackdrop
                GeometryReader { geo in
                    ZStack {
                        MetalDiscView(model: model, dropState: dropState)
                        GuidesOverlay(model: model, size: geo.size)
                            .allowsHitTesting(false)
                    }
                }
            }
            .ignoresSafeArea(.container, edges: .top)

            // Safe-area chrome: transient toast top-left, floating studio bar bottom-center.
            VStack {
                HStack(alignment: .top) {
                    transientToast
                    Spacer()
                }
                Spacer()
                bottomStudioBar
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            CanvasDropOverlay(model: model, state: dropState)
        }
        .clipped()
    }

    @ViewBuilder
    private var transientToast: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.isComputing || model.exportProgress != nil || model.status != nil {
                HStack(spacing: 8) {
                    if model.isComputing {
                        ProgressView().controlSize(.mini)
                        Text("Composing…")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                    } else if let status = model.status {
                        Text(status)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    if let p = model.exportProgress {
                        ProgressView(value: p)
                            .frame(width: 86)
                            .controlSize(.small)
                            .tint(Theme.accent)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassCapsule()
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }

            if let failure = model.saveFailure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.warn)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glass(12)
            }
        }
        .frame(maxWidth: 460, alignment: .leading)
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.isComputing)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.status)
    }

    @ViewBuilder
    private var bottomStudioBar: some View {
        switch model.mode {
        case .design:
            DesignStageBar(model: model)
        case .animate:
            AnimateStageBar(model: model)
        case .mixtape:
            MixtapeStageBar(model: model)
        }
    }
}

// MARK: - Bottom Floating Studio Bar (Design Mode)

/// Minimal native Liquid Glass floating bar: Spin, Stereo Eye Preview (in 3D Stereo),
/// quick view toggles (Guides, Snap, 3D Mesh, Studio Light), and Camera Reset.
struct DesignStageBar: View {
    @Bindable var model: StudioModel
    @State private var showLightPopover = false
    @State private var hoveredTooltip: String?

    private var showsStereoEyes: Bool {
        model.project.renderStyle == .stereoParallax3D && model.project.animation.mode == .static3D
    }

    private func setTooltip(_ text: String, active: Bool) {
        if active {
            hoveredTooltip = text
        } else if hoveredTooltip == text {
            hoveredTooltip = nil
        }
    }

    var body: some View {
        let spinHelp = model.spinning ? "Pause Disc Spin (Space)" : "Spin Disc Preview (Space)"
        let stereoHelp = "Stereo Eye Preview · Left, Center, or Right binocular angle"
        let guidesHelp = "Ring & Clock Guides · \(model.showGuides ? "On" : "Off")"
        let snapHelp = "Polar Snap (15° · 24/41/58 mm) · \(model.snapEnabled ? "On" : "Off")"
        let meshHelp = "3D Guide Mesh Overlay · \(model.render.showOverlay ? "On" : "Off")"
        let lightHelp = "Studio Lamp Angle (or Option-drag disc)"
        let viewingHelp = "Viewing Setup · \(model.viewingPreset.label)"
        let resetHelp = "Reset Camera View (⌘0)"

        HStack(spacing: 6) {
            StageIconButton(
                symbol: model.spinning ? "pause.fill" : "play.fill",
                active: model.spinning,
                prominentActive: true,
                label: model.spinning ? "Pause Spin" : "Spin Disc",
                help: spinHelp,
                onHoverChange: { setTooltip(spinHelp, active: $0) }
            ) {
                model.spinning.toggle()
            }

            if showsStereoEyes {
                stageDivider
                HStack(spacing: 6) {
                    Image(systemName: "eyeglasses")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .accessibilityHidden(true)
                    Picker("Stereo Eye", selection: $model.stereoEyePreview) {
                        Text("L").tag(StereoEyePreview.left)
                        Text("Center").tag(StereoEyePreview.center)
                        Text("R").tag(StereoEyePreview.right)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 146)
                }
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
                .onHover { setTooltip(stereoHelp, active: $0) }
                .help(stereoHelp)
            }

            stageDivider

            StageIconButton(
                symbol: "circle.grid.cross",
                active: model.showGuides,
                label: "Show Guides",
                help: guidesHelp,
                onHoverChange: { setTooltip(guidesHelp, active: $0) }
            ) {
                model.showGuides.toggle()
            }

            StageIconButton(
                symbol: "dot.squareshape.split.2x2",
                active: model.snapEnabled,
                label: "Snap to Grid",
                help: snapHelp,
                onHoverChange: { setTooltip(snapHelp, active: $0) }
            ) {
                model.snapEnabled.toggle()
            }

            StageIconButton(
                symbol: "cube.transparent",
                active: model.render.showOverlay,
                label: "3D Guide Mesh",
                help: meshHelp,
                onHoverChange: { setTooltip(meshHelp, active: $0) }
            ) {
                model.render.showOverlay.toggle()
            }

            StageIconButton(
                symbol: "sun.max",
                active: showLightPopover,
                label: "Studio Light",
                help: lightHelp,
                onHoverChange: { setTooltip(lightHelp, active: $0) }
            ) {
                hoveredTooltip = nil
                showLightPopover.toggle()
            }
            .popover(isPresented: $showLightPopover, arrowEdge: .top) {
                StudioLightPopover(model: model)
            }

            Menu {
                ForEach(ViewingConfigurationPreset.allCases) { preset in
                    Button {
                        model.applyViewingPreset(preset)
                    } label: {
                        if model.viewingPreset == preset {
                            Label(preset.label, systemImage: "checkmark")
                        } else {
                            Label(preset.label, systemImage: preset.symbol)
                        }
                    }
                }
                Divider()
                Toggle("Show Bowtie Sweet-Spot Guide", isOn: $model.showBowtieGuide)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: model.viewingPreset.symbol)
                        .font(.system(size: 11.5, weight: .medium))
                    Text(model.viewingPreset.shortLabel)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(model.viewingPreset == .benchDefault ? Color.white.opacity(0.84) : Theme.accent)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(
                    model.viewingPreset == .benchDefault ? Color.clear : Theme.accent.opacity(0.16),
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { setTooltip(viewingHelp, active: $0) }
            .help(viewingHelp)

            stageDivider

            CameraAxisLockButton(model: model, onHoverChange: { setTooltip(model.cameraAxisLock.tooltip, active: $0) })

            StageIconButton(
                symbol: "arrow.counterclockwise",
                active: false,
                label: "Reset Camera",
                help: resetHelp,
                onHoverChange: { setTooltip(resetHelp, active: $0) }
            ) {
                model.resetView()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassCapsule()
        .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
        .overlay(alignment: .top) {
            StageTooltipPill(text: showLightPopover ? nil : hoveredTooltip)
                .offset(y: -34)
        }
    }

    private var stageDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }
}

private struct StudioLightPopover: View {
    @Bindable var model: StudioModel

    var body: some View {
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Studio Lamp")
                .font(Theme.sectionHeader)
            InstrumentSlider(label: "Elevation", value: elevation, range: 5...85) {
                String(format: "%.0f°", $0)
            }
            InstrumentSlider(label: "Azimuth", value: azimuth, range: 0...360) {
                String(format: "%.0f°", $0)
            }
            Text("Tip: Hold Option and drag on the disc to move the light directly.")
                .font(Theme.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 240)
    }
}

/// Crisp floating hover tooltip rendered above the bottom studio bar so tooltips stay
/// immediately legible over the 60 fps Metal canvas and macOS 26 Liquid Glass surfaces.
private struct StageTooltipPill: View {
    let text: String?

    var body: some View {
        Group {
            if let text {
                Text(text)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.95))
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(hex: 0x11151E).opacity(0.94), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.55), radius: 10, y: 4)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: text)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct CameraAxisLockButton: View {
    @Bindable var model: StudioModel
    var onHoverChange: ((Bool) -> Void)? = nil
    @State private var hovered = false

    private var isLocked: Bool { model.cameraAxisLock != .free }

    var body: some View {
        Menu {
            ForEach(CameraAxisLock.allCases) { option in
                Button {
                    model.cameraAxisLock = option
                } label: {
                    if model.cameraAxisLock == option {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Label(option.label, systemImage: option.symbol)
                    }
                }
            }
        } label: {
            Image(systemName: model.cameraAxisLock.symbol)
                .font(.system(size: 12.5, weight: isLocked ? .semibold : .medium))
                .foregroundStyle(isLocked ? Theme.accent : (hovered ? .white : Color.white.opacity(0.84)))
                .frame(width: 28, height: 28)
                .background(
                    isLocked
                        ? Theme.accent.opacity(0.18)
                        : (hovered ? Color.white.opacity(0.08) : Color.clear),
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHovered in
            hovered = isHovered
            onHoverChange?(isHovered)
        }
        .help(model.cameraAxisLock.tooltip)
        .accessibilityLabel(model.cameraAxisLock.tooltip)
    }
}

private struct StageIconButton: View {
    let symbol: String
    let active: Bool
    var prominentActive = false
    let label: String
    let help: String
    var onHoverChange: ((Bool) -> Void)? = nil
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(foreground)
                .background(background, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered in
            hovered = isHovered
            onHoverChange?(isHovered)
        }
        .onDisappear {
            if hovered {
                hovered = false
                onHoverChange?(false)
            }
        }
        .help(help)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var foreground: Color {
        if active && prominentActive { return Color.black.opacity(0.92) }
        if active { return Theme.accent }
        return hovered ? Color.white.opacity(0.96) : Color.white.opacity(0.72)
    }

    private var background: Color {
        if active && prominentActive { return Theme.accent }
        if active { return Theme.accent.opacity(0.20) }
        return hovered ? Color.white.opacity(0.12) : .clear
    }
}

// MARK: - Bottom Floating Studio Bar (Animate Mode)

struct AnimateStageBar: View {
    @Bindable var model: StudioModel
    @State private var hoveredTooltip: String?

    private func setTooltip(_ text: String, active: Bool) {
        if active {
            hoveredTooltip = text
        } else if hoveredTooltip == text {
            hoveredTooltip = nil
        }
    }

    var body: some View {
        let rockHelp = model.rocking ? "Pause Auto-Rock (Space)" : "Auto-Rock Disc −25° ↔ +25° (Space)"
        let tiltHelp = "Drag to preview hologram tilt angle (−25° to +25°)"
        let lightHelp = "Viewing light used to optimize frame separation"
        let resetHelp = "Reset Camera View (⌘0)"

        HStack(spacing: 12) {
            StageIconButton(
                symbol: model.rocking ? "pause.fill" : "play.fill",
                active: model.rocking,
                prominentActive: true,
                label: model.rocking ? "Pause Auto-Rock" : "Play Auto-Rock",
                help: rockHelp,
                onHoverChange: { setTooltip(rockHelp, active: $0) }
            ) {
                model.rocking.toggle()
            }

            VStack(alignment: .leading, spacing: 2) {
                Slider(value: $model.render.tiltDeg, in: TiltResponseModel.tiltRangeDeg) { Text("Tilt") }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 230)
                    .disabled(model.rocking)
                    .accessibilityLabel("Disc tilt")
                    .accessibilityValue(String(format: "%.0f degrees", model.render.tiltDeg))
                HStack {
                    Text("−25°")
                    Spacer()
                    Text(frameLabel).foregroundStyle(Color.white.opacity(0.92))
                    Spacer()
                    Text("+25°")
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.65))
                .frame(width: 230)
            }
            .onHover { setTooltip(tiltHelp, active: $0) }
            .help(tiltHelp)

            Text(String(format: "%+.0f°", model.render.tiltDeg))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 38, alignment: .trailing)

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 22)

            Picker("Light", selection: $model.discAnimation.illuminant) {
                ForEach(Illuminant.allCases) { Text($0.shortLabel).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 220)
            .onHover { setTooltip(lightHelp, active: $0) }
            .help(lightHelp)

            CameraAxisLockButton(model: model, onHoverChange: { setTooltip(model.cameraAxisLock.tooltip, active: $0) })

            StageIconButton(
                symbol: "arrow.counterclockwise",
                active: false,
                label: "Reset Camera",
                help: resetHelp,
                onHoverChange: { setTooltip(resetHelp, active: $0) }
            ) {
                model.resetView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glass(18)
        .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
        .overlay(alignment: .top) {
            StageTooltipPill(text: hoveredTooltip)
                .offset(y: -34)
        }
    }

    private var frameLabel: String {
        guard model.project.animation.mode == .tiltFlipbook else { return model.project.animation.mode.label }
        return "Frame \(model.currentFrameIndex + 1) of \(model.project.animation.resolvedFrameCount)"
    }
}

// MARK: - Bottom Floating Studio Bar (Mixtape Mode)

struct MixtapeStageBar: View {
    @Bindable var model: StudioModel
    @State private var hoveredTooltip: String?
    @State private var addMediaHovered = false

    private func setTooltip(_ text: String, active: Bool) {
        if active {
            hoveredTooltip = text
        } else if hoveredTooltip == text {
            hoveredTooltip = nil
        }
    }

    var body: some View {
        let spinHelp = model.spinning ? "Pause Disc Spin (Space)" : "Spin Disc Preview (Space)"
        let addHelp = "Add playable files to the disc, or drag and drop anywhere on the canvas"
        let resetHelp = "Reset Camera View (⌘0)"
        let count = model.project.mediaFiles.count

        HStack(spacing: 8) {
            StageIconButton(
                symbol: model.spinning ? "pause.fill" : "play.fill",
                active: model.spinning,
                prominentActive: true,
                label: model.spinning ? "Pause Spin" : "Spin Disc",
                help: spinHelp,
                onHoverChange: { setTooltip(spinHelp, active: $0) }
            ) {
                model.spinning.toggle()
            }

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 22)

            Button { model.chooseMedia(for: nil) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.media)
                    Text(count == 0
                         ? "Add Disc Files…"
                         : "\(count) file\(count == 1 ? "" : "s") · \(formatBytes(model.project.mediaBytes))")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    addMediaHovered ? Theme.surfaceHover : Theme.surfaceElevated,
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { isHovered in
                addMediaHovered = isHovered
                setTooltip(addHelp, active: isHovered)
            }
            .help(addHelp)

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 22)

            CameraAxisLockButton(model: model, onHoverChange: { setTooltip(model.cameraAxisLock.tooltip, active: $0) })

            StageIconButton(
                symbol: "arrow.counterclockwise",
                active: false,
                label: "Reset Camera",
                help: resetHelp,
                onHoverChange: { setTooltip(resetHelp, active: $0) }
            ) {
                model.resetView()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glass(18)
        .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
        .overlay(alignment: .top) {
            StageTooltipPill(text: hoveredTooltip)
                .offset(y: -34)
        }
    }
}

struct CanvasDropOverlay: View {
    let model: StudioModel
    let state: CanvasDropState

    var body: some View {
        if state.isTargeted {
            let message = model.mode == .mixtape
                ? "Drop files anywhere to add to your hybrid disc"
                : "Drop projects, 3D models, Gaussian splats, images, GIFs, or disc media"
            ZStack {
                Theme.accent.opacity(0.07)
                    .ignoresSafeArea(.container, edges: .top)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .padding(16)
                Label(message, systemImage: "square.and.arrow.down")
                    .font(Theme.labelMedium)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color(hex: 0x0D1118).opacity(0.92), in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.65), lineWidth: 1))
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Guides Overlay

/// Snap rings, clock axes and the selected layer outline projected onto the disc.
struct GuidesOverlay: View {
    @Bindable var model: StudioModel
    let size: CGSize

    var body: some View {
        Canvas { ctx, size in
            let render = model.render
            let aspect = Float(max(size.width, 1) / max(size.height, 1))
            func point(_ p: SIMD2<Double>, height: Double = 0) -> CGPoint? {
                render.viewPoint(disc: p, height: height, aspect: aspect)
                    .map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            }
            func polyline(_ pts: [SIMD2<Double>], closed: Bool, height: Double = 0) -> Path {
                var path = Path()
                var started = false
                for p in pts {
                    guard let q = point(p, height: height) else { started = false; continue }
                    if started { path.addLine(to: q) } else { path.move(to: q); started = true }
                }
                if closed { path.closeSubpath() }
                return path
            }
            func circle(center: SIMD2<Double>, radius: Double, segments: Int = 96, height: Double = 0) -> Path {
                polyline((0..<segments).map { k in
                    let a = Double(k) / Double(segments) * 2 * .pi
                    return center + SIMD2(cos(a), sin(a)) * radius
                }, closed: true, height: height)
            }
            let snap = model.activeSnap
            if model.showBowtieGuide && model.mode == .design {
                let halfWedge = max(20.0, model.viewingPreset.darkWedgeHalfAngleDeg > 0 ? model.viewingPreset.darkWedgeHalfAngleDeg : 30.0)
                // Dark optical dead-zone wedges at 3:00 (0°) and 9:00 (180°) under right-side lamp illumination.
                for centerDeg in [0.0, 180.0] {
                    let steps = 28
                    var pts: [SIMD2<Double>] = []
                    for k in 0...steps {
                        let a = (centerDeg - halfWedge + Double(k) / Double(steps) * (halfWedge * 2)) * .pi / 180
                        pts.append(SIMD2(cos(a), sin(a)) * BD.outerRadiusMm)
                    }
                    for k in (0...steps).reversed() {
                        let a = (centerDeg - halfWedge + Double(k) / Double(steps) * (halfWedge * 2)) * .pi / 180
                        pts.append(SIMD2(cos(a), sin(a)) * BD.innerRadiusMm)
                    }
                    let wedge = polyline(pts, closed: true)
                    ctx.fill(wedge, with: .color(Color.black.opacity(0.32)))
                    ctx.stroke(wedge, with: .color(Theme.warn.opacity(0.38)), style: StrokeStyle(lineWidth: 0.9, dash: [4, 4]))
                }
                // Luminous hero bowtie sweet-spot arcs at 12:00 (90°) and 6:00 (270°).
                let sweetHalf = 90.0 - halfWedge
                for heroDeg in [90.0, 270.0] {
                    let steps = 32
                    let arcPts = (0...steps).map { k -> SIMD2<Double> in
                        let a = (heroDeg - sweetHalf + Double(k) / Double(steps) * (sweetHalf * 2)) * .pi / 180
                        return SIMD2(cos(a), sin(a)) * (BD.outerRadiusMm + 0.6)
                    }
                    ctx.stroke(polyline(arcPts, closed: false), with: .color(Theme.accent.opacity(0.68)),
                               style: StrokeStyle(lineWidth: 1.6))
                }
            }
            if model.showGuides && model.mode == .design {
                for ring in PolarSnap.rings {
                    let hit = snap?.ring == ring
                    ctx.stroke(circle(center: .zero, radius: ring),
                               with: .color(hit ? Theme.accent : Color.white.opacity(0.09)),
                               style: StrokeStyle(lineWidth: hit ? 1.5 : 0.75, dash: hit ? [] : [3, 5]))
                }
                for axis in PolarSnap.axes {
                    let a = axis * .pi / 180
                    let hit = snap?.axis == axis
                    ctx.stroke(polyline([SIMD2(cos(a), sin(a)) * 20, SIMD2(cos(a), sin(a)) * 59], closed: false),
                               with: .color(hit ? Theme.accent : Color.white.opacity(0.07)),
                               style: StrokeStyle(lineWidth: hit ? 1.5 : 0.75))
                }
            }
            let selected = model.selectedLayers
            guard model.mode == .design, !selected.isEmpty else { return }
            if model.showGuides, selected.count == 1, let only = selected.first {
                let isCover = only.fillMode == .cover && only.kind != .curvedText3D
                if !isCover {
                    for axis in only.symmetryAxisAnglesDeg {
                        let d = SIMD2(cos(axis * .pi / 180), sin(axis * .pi / 180))
                        ctx.stroke(polyline([d * -59, d * 59], closed: false),
                                   with: .color(Theme.accent.opacity(0.35)),
                                   style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    }
                }
            }
            let lift = render.showOverlay ? render.overlayLiftMm + 0.7 : 0
            for layer in selected {
                let isPrimary = layer.id == model.selection
                let highlight = Theme.accent.opacity(isPrimary || selected.count == 1 ? 0.88 : 0.72)
                let isCover = layer.fillMode == .cover && layer.kind != .curvedText3D
                if isCover {
                    ctx.stroke(circle(center: .zero, radius: BD.innerRadiusMm, segments: 96, height: lift),
                               with: .color(highlight), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    ctx.stroke(circle(center: .zero, radius: BD.outerRadiusMm, segments: 96, height: lift),
                               with: .color(highlight), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    continue
                }
                for inst in layer.symmetryInstances {
                    let a = inst.angleDeg * .pi / 180
                    switch layer.content {
                    case .curvedText3D(let spec):
                        let span = spec.arcSpanDeg ?? CurvedText3D.autoArcSpanDeg(spec, radiusMm: layer.radiusMm)
                        let halfR = max(spec.fontSizeMm * 0.55, 2.2)
                        let lo = layer.radiusMm - halfR
                        let hi = layer.radiusMm + halfR
                        let steps = 48
                        var pts: [SIMD2<Double>] = []
                        for k in 0...steps {
                            let t = a + (Double(k) / Double(steps) - 0.5) * span * .pi / 180
                            pts.append(SIMD2(cos(t), sin(t)) * hi)
                        }
                        for k in (0...steps).reversed() {
                            let t = a + (Double(k) / Double(steps) - 0.5) * span * .pi / 180
                            pts.append(SIMD2(cos(t), sin(t)) * lo)
                        }
                        ctx.stroke(polyline(pts, closed: true, height: lift), with: .color(highlight),
                                   style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    case .model3D, .design2D:
                        let c = SIMD2(cos(a), sin(a)) * layer.radiusMm
                        ctx.stroke(circle(center: c, radius: max(3, layer.scale * 1.1), segments: 48, height: lift),
                                   with: .color(highlight), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                        if let q = point(c, height: lift) {
                            ctx.fill(Path(ellipseIn: CGRect(x: q.x - 2.5, y: q.y - 2.5, width: 5, height: 5)), with: .color(highlight))
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
