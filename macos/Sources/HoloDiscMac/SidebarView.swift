import AppKit
import HoloDiscCore
import SwiftUI

/// Native collapsible left studio sidebar (`NavigationSplitView` sidebar column):
/// Pinned Disc Overview & Quick Add bar on top, independently scrolling Layers list in the middle
/// (with zero hover layout shift, drag-to-reorder, inline rename, context menus), and pinned
/// Starter Looks + Saved 3D Assets controls at the bottom so adding many layers never pushes tools off-screen.
struct SidebarView: View {
    @Bindable var model: StudioModel
    @State private var renamingLayerID: UUID?
    @State private var renameDraft = ""
    @State private var showStarterLooks = false
    @FocusState private var renameFocused: Bool

    /// Layers displayed front-to-back (topmost layer first).
    private var displayLayers: [DiscLayer] {
        model.displayLayers
    }

    var body: some View {
        VStack(spacing: 0) {
            pinnedTopControls
            Divider()
            layersList
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            sidebarFooter
        }
    }

    // MARK: - Pinned Top Controls (Disc Overview + Quick Add)

    private var pinnedTopControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            discOverviewButton
            pinnedQuickAddBar
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var discOverviewButton: some View {
        let isSelected = !model.hasSelection && model.mode == .design
        return Button {
            model.clearSelection()
            model.mode = .design
            if !model.showInspector { model.toggleInspector() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: model.project.renderStyle.creativeSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.accent : .secondary)
                    .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.project.title.isEmpty ? "Untitled Disc" : model.project.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(model.project.renderStyle.creativeLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 7)
            .background(
                isSelected ? Theme.accent.opacity(0.16) : Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show Disc Settings & Hologram Style")
    }

    private var pinnedQuickAddBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Quick Add")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)

            HStack(spacing: 5) {
                SidebarQuickTile(
                    title: "Text",
                    symbol: "textformat",
                    help: "Add curved 3D text (⇧⌘T)"
                ) {
                    model.addCurvedText()
                }

                Menu {
                    ForEach(ParametricShape.allCases) { shape in
                        Button { model.addShape(shape) } label: {
                            Label(shape.label, systemImage: shape.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "star")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                        Text("Shape")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Theme.textFaint)
                    }
                    .padding(.horizontal, 7)
                    .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                    .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .tint(.primary)
                .help("Add a parametric 3D shape")
            }

            HStack(spacing: 5) {
                SidebarQuickTile(
                    title: "Photo",
                    symbol: "wand.and.stars",
                    accentIcon: true,
                    disabled: model.meshy.isWorking,
                    help: "Turn a prompt or photo into a 3D hologram with Depth Pro 2 (⇧⌘D)"
                ) {
                    model.openDepthStudio()
                }

                SidebarQuickTile(
                    title: "AI 3D",
                    symbol: "cube.transparent",
                    disabled: model.depth.isWorking,
                    help: "Generate a 3D model with Meshy (⇧⌘G)"
                ) {
                    model.openMeshyStudio()
                }
            }

            SidebarQuickTile(
                title: "Import File…",
                symbol: "square.and.arrow.down",
                help: "Import 3D models, Gaussian splats, images, GIFs, or disc media (⌘I)"
            ) {
                model.chooseImport()
            }
        }
    }

    // MARK: - Scrolling Layers List

    private var layersList: some View {
        List {
            layersSection
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private var layersSection: some View {
        Section {
            if displayLayers.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No layers yet")
                        .font(Theme.labelMedium)
                        .foregroundStyle(.secondary)
                    Text("Use Quick Add above or pick a Starter Look below.")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        showStarterLooks = true
                    } label: {
                        Label("Browse Starter Looks…", systemImage: "sparkles")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
            } else {
                let selectedCount = model.selectedLayerIDs.count
                let selected = model.selectedLayers
                let anySelectedVisible = selected.contains(where: \.isVisible)
                let hasNonCoverSelection = selected.contains { $0.kind == .curvedText3D || $0.fillMode != .cover }
                let canMoveSelectionForward = model.canMoveSelection(by: 1)
                let canMoveSelectionBackward = model.canMoveSelection(by: -1)
                ForEach(displayLayers) { layer in
                    SidebarLayerRow(
                        layer: layer,
                        icon: layerIcon(layer),
                        isSelected: model.isLayerSelected(layer.id),
                        selectedCount: selectedCount,
                        anySelectedVisible: anySelectedVisible,
                        hasNonCoverSelection: hasNonCoverSelection,
                        canMoveSelectionForward: canMoveSelectionForward,
                        canMoveSelectionBackward: canMoveSelectionBackward,
                        isTopmost: layer.id == displayLayers.first?.id,
                        isBottommost: layer.id == displayLayers.last?.id,
                        isRenaming: renamingLayerID == layer.id,
                        renameDraft: $renameDraft,
                        renameFocused: $renameFocused,
                        onSelect: { modifiers in
                            model.selectLayer(layer.id, modifiers: modifiers)
                            if model.mode != .design { model.mode = .design }
                        },
                        onToggleVisibility: { model.toggleVisibility(layer.id) },
                        onBeginRename: { beginRename(layer) },
                        onCommitRename: { commitRename(layer.id) },
                        onDuplicate: { model.duplicateLayer(layer.id) },
                        onMirror: { model.mirrorLayer(layer.id) },
                        onSnapToRing: { model.snapLayerToRing(layer.id) },
                        onBringForward: { model.move(layer.id, by: 1) },
                        onSendBackward: { model.move(layer.id, by: -1) },
                        onDelete: { model.delete(layer.id) },
                        onDuplicateSelection: { model.duplicateSelection() },
                        onMirrorSelection: { model.mirrorSelection() },
                        onSnapSelectionToRing: { model.snapSelectionToRing() },
                        onToggleSelectionVisibility: { model.toggleSelectionVisibility() },
                        onBringSelectionForward: { model.moveSelection(by: 1) },
                        onSendSelectionBackward: { model.moveSelection(by: -1) },
                        onDeleteSelection: { model.deleteSelection() }
                    )
                    .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                }
                .onMove { offsets, destination in
                    model.moveLayers(fromDisplayOffsets: offsets, toDisplayOffset: destination)
                }
            }
        } header: {
            let totalCount = model.project.layers.count
            let selectedCount = model.selectedLayerIDs.count
            HStack(spacing: 6) {
                Text("Layers")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if totalCount > 0 {
                    Text(selectedCount > 1 ? "\(selectedCount) of \(totalCount)" : "\(totalCount)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(selectedCount > 1 ? Theme.accent : Theme.textFaint)
                }
                Spacer()
                Menu {
                    Button { model.addCurvedText() } label: {
                        Label("Curved Text", systemImage: "textformat")
                    }
                    Menu {
                        ForEach(ParametricShape.allCases) { shape in
                            Button { model.addShape(shape) } label: {
                                Label(shape.label, systemImage: shape.symbol)
                            }
                        }
                    } label: {
                        Label("3D Shape", systemImage: "star")
                    }
                    Divider()
                    Button { model.openDepthStudio() } label: {
                        Label("Photo → 3D Hologram…", systemImage: "wand.and.stars")
                    }
                    .disabled(model.meshy.isWorking)
                    Button { model.openMeshyStudio() } label: {
                        Label("AI 3D Model (Meshy)…", systemImage: "cube.transparent")
                    }
                    .disabled(model.depth.isWorking)
                    Divider()
                    Button { model.chooseImport() } label: {
                        Label("Import File…", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 18)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Add a new layer")
                .accessibilityLabel("Add layer")
            }
        }
    }

    // MARK: - Pinned Footer (Starter Looks + Saved 3D Assets)

    private var sidebarFooter: some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 4) {
                SidebarFooterButton(
                    title: "Starter Looks",
                    symbol: "sparkles",
                    accentIcon: true,
                    showsChevron: true,
                    help: "Load a ready-to-customize holographic disc template"
                ) {
                    showStarterLooks.toggle()
                }
                .popover(isPresented: $showStarterLooks, arrowEdge: .trailing) {
                    StarterLooksPopover { template in
                        showStarterLooks = false
                        model.applyTemplate(template)
                    }
                }

                SidebarFooterButton(
                    title: "Saved 3D Assets",
                    symbol: "tray.full",
                    disabled: model.isGenerating,
                    help: "Browse previously generated depth holograms and 3D models"
                ) {
                    model.openSavedAssets()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Helpers

    private func layerIcon(_ layer: DiscLayer) -> String {
        switch layer.kind {
        case .model3D: "cube"
        case .design2D: model.project.animation.flipbook?.layerID == layer.id ? "film" : "photo"
        case .curvedText3D: "textformat"
        }
    }

    private func beginRename(_ layer: DiscLayer) {
        renamingLayerID = layer.id
        renameDraft = layer.name
        renameFocused = true
    }

    private func commitRename(_ id: UUID) {
        guard renamingLayerID == id else { return }
        model.renameLayer(id, to: renameDraft)
        renamingLayerID = nil
        renameFocused = false
    }
}

// MARK: - Sidebar Layer Row (Zero Hover Layout Shift)

private struct SidebarLayerRow: View {
    let layer: DiscLayer
    let icon: String
    let isSelected: Bool
    let selectedCount: Int
    let anySelectedVisible: Bool
    let hasNonCoverSelection: Bool
    let canMoveSelectionForward: Bool
    let canMoveSelectionBackward: Bool
    let isTopmost: Bool
    let isBottommost: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    var renameFocused: FocusState<Bool>.Binding

    let onSelect: (SelectionModifiers) -> Void
    let onToggleVisibility: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onDuplicate: () -> Void
    let onMirror: () -> Void
    let onSnapToRing: () -> Void
    let onBringForward: () -> Void
    let onSendBackward: () -> Void
    let onDelete: () -> Void
    let onDuplicateSelection: () -> Void
    let onMirrorSelection: () -> Void
    let onSnapSelectionToRing: () -> Void
    let onToggleSelectionVisibility: () -> Void
    let onBringSelectionForward: () -> Void
    let onSendSelectionBackward: () -> Void
    let onDeleteSelection: () -> Void

    @State private var hovered = false
    @State private var lastPlainTapAt: Date = .distantPast

    private var isCover: Bool {
        layer.kind != .curvedText3D && layer.fillMode == .cover
    }

    private var showsVisibilityToggle: Bool {
        hovered || !layer.isVisible
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(
                    !layer.isVisible ? Theme.textFaint
                    : (isSelected ? Theme.accent : .secondary)
                )
                .frame(width: 16, height: 20)

            if isRenaming {
                TextField("Layer name", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focused(renameFocused)
                    .onSubmit { onCommitRename() }
                    .onChange(of: renameFocused.wrappedValue) { _, focused in
                        if !focused { onCommitRename() }
                    }
            } else {
                Text(layer.name)
                    .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(layer.isVisible ? .primary : Theme.textFaint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if isCover {
                    Text("Full")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isSelected ? Theme.accent : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Theme.surfaceElevated, in: Capsule())
                        .fixedSize()
                } else if let badge = layer.symmetryBadge {
                    Text(badge)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.textFaint)
                        .fixedSize()
                }

                // Always reserve the 20×20 visibility slot so hovering never shifts row height or text width.
                Button(action: onToggleVisibility) {
                    Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                        .font(.system(size: 11))
                        .foregroundStyle(layer.isVisible ? .secondary : Theme.textFaint)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(showsVisibilityToggle ? 1 : 0)
                .allowsHitTesting(showsVisibilityToggle)
                .help(layer.isVisible ? "Hide Layer" : "Show Layer")
                .accessibilityLabel(layer.isVisible ? "Hide \(layer.name)" : "Show \(layer.name)")
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            isSelected
                ? Theme.accent.opacity(0.18)
                : (hovered ? Theme.surfaceSubtle : .clear),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture {
            guard !isRenaming else { return }
            let event = NSApp.currentEvent
            let flags = event?.modifierFlags ?? NSEvent.modifierFlags
            let modifiers = SelectionModifiers(eventFlags: flags)
            let now = Date()
            let isDoubleClick = modifiers.isEmpty
                && ((event?.clickCount ?? 1) >= 2 || now.timeIntervalSince(lastPlainTapAt) <= NSEvent.doubleClickInterval)
            if isDoubleClick {
                lastPlainTapAt = .distantPast
                onSelect([])
                onBeginRename()
            } else {
                lastPlainTapAt = modifiers.isEmpty ? now : .distantPast
                onSelect(modifiers)
            }
        }
        .contextMenu {
            if isSelected && selectedCount > 1 {
                Button("Duplicate \(selectedCount) Layers") { onDuplicateSelection() }
                if hasNonCoverSelection {
                    Button("Mirror \(selectedCount) Layers") { onMirrorSelection() }
                    Button("Snap \(selectedCount) Layers to Ring") { onSnapSelectionToRing() }
                }
                Divider()
                Button(anySelectedVisible ? "Hide \(selectedCount) Layers" : "Show \(selectedCount) Layers") {
                    onToggleSelectionVisibility()
                }
                Button("Bring Forward") { onBringSelectionForward() }.disabled(!canMoveSelectionForward)
                Button("Send Backward") { onSendSelectionBackward() }.disabled(!canMoveSelectionBackward)
                Divider()
                Button("Delete \(selectedCount) Layers", role: .destructive) { onDeleteSelection() }
            } else {
                Button("Rename") { onBeginRename() }
                Button("Duplicate") { onDuplicate() }
                if !isCover {
                    Button("Mirror") { onMirror() }
                    Button("Snap to Ring") { onSnapToRing() }
                }
                Divider()
                Button(layer.isVisible ? "Hide" : "Show") { onToggleVisibility() }
                Button("Bring Forward") { onBringForward() }.disabled(isTopmost)
                Button("Send Backward") { onSendBackward() }.disabled(isBottommost)
                Divider()
                Button("Delete", role: .destructive) { onDelete() }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(layer.name), \(layer.isVisible ? "visible" : "hidden")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Pinned Quick Add Tile & Footer Controls

private struct SidebarQuickTile: View {
    let title: String
    let symbol: String
    var accentIcon = false
    var disabled = false
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accentIcon ? Theme.accent : .secondary)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
            .background(
                hovered ? Theme.surfaceHover : Theme.surfaceElevated,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .onHover { hovered = $0 }
        .help(help)
    }
}

private struct SidebarFooterButton: View {
    let title: String
    let symbol: String
    var accentIcon = false
    var showsChevron = false
    var disabled = false
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(accentIcon ? Theme.accent : .secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(accentIcon ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.textFaint)
                }
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
            .background(
                hovered ? Theme.surfaceSubtle : .clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .onHover { hovered = $0 }
        .help(help)
    }
}

private struct StarterLooksPopover: View {
    let onPick: (StarterTemplate) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Starter Looks")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .padding(.top, 2)

            VStack(spacing: 2) {
                ForEach(StarterTemplate.allCases) { template in
                    StarterLookRow(template: template) {
                        onPick(template)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 264)
    }
}

private struct StarterLookRow: View {
    let template: StarterTemplate
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovered ? Theme.accent.opacity(0.18) : Theme.surfaceElevated)
                    Image(systemName: template.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(hovered ? Theme.accent : .secondary)
                }
                .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 1) {
                    Text(template.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(template.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 32)
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .background(hovered ? Theme.surfaceSubtle : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("\(template.label) — \(template.subtitle)")
    }
}
