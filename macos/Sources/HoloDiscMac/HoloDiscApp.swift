import AppKit
import HoloDiscCore
import SwiftUI

@main
struct HoloDiscApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = StudioModel.shared

    var body: some Scene {
        // One studio, one window. A unique `Window` (not a `WindowGroup`): opening a project
        // from Finder must not put a second window onto the same model.
        Window("HoloDisc", id: "studio") {
            ContentView(model: model)
                .frame(minWidth: 1120, minHeight: 700)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1460, height: 900)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(!model.canUndo)
                Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            }
            // File: project documents first (⌘N replaces "New Window" — one
            // studio window), then creation actions, save, import / export.
            CommandGroup(replacing: .newItem) {
                Button("New Project") { model.newProject() }.keyboardShortcut("n")
                Button("Open…") { model.openProject() }.keyboardShortcut("o")
                Menu("Open Recent") {
                    ForEach(model.recentProjects, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) { model.openProject(at: url) }
                    }
                    if !model.recentProjects.isEmpty { Divider() }
                    Button("Clear Menu") { model.clearRecentProjects() }.disabled(model.recentProjects.isEmpty)
                }
                Divider()
                Button("Add Curved Text") { model.addCurvedText() }.keyboardShortcut("t", modifiers: [.command, .shift])
                Menu("Add Shape") {
                    ForEach(ParametricShape.allCases) { shape in Button(shape.label) { model.addShape(shape) } }
                }
                Button("Photo → 3D Hologram (Depth Pro 2)…") { model.openDepthStudio() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(model.meshy.isWorking)
                Button("AI 3D Model (Meshy)…") { model.openMeshyStudio() }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(model.depth.isWorking)
                Button("Saved 3D Assets…") { model.openSavedAssets() }
                    .disabled(model.isGenerating)
                Divider()
                Button("Connect Agents…") { model.showOnboardingSheet = true }
            }
            CommandGroup(after: .saveItem) {
                Button("Save") { model.saveProject() }.keyboardShortcut("s")
                Button("Save As…") { model.saveProjectAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .importExport) {
                Button("Import…") { model.chooseImport() }.keyboardShortcut("i")
                Button("Export .iso…") { model.exportISO() }.keyboardShortcut("e")
                Button("Zoetrope Decal…") { model.showZoetropeSheet = true }.keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                Button("Burn Disc…") { model.showBurnSheet = true }.keyboardShortcut("b")
            }
            CommandMenu("Layer") {
                Button("Select All Layers") { model.selectAllLayers() }
                    .disabled(model.project.layers.isEmpty)
                Divider()
                Button("Duplicate") { model.duplicateSelection() }.keyboardShortcut("d").disabled(!model.hasSelection)
                Button("Mirror") { model.mirrorSelection() }.keyboardShortcut("m", modifiers: [.command, .option])
                    .disabled(!model.hasSelection)
                Button("Snap to Ring") { model.snapSelectionToRing() }.keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(!model.hasSelection)
                Divider()
                Button("Delete") { model.deleteSelection() }.keyboardShortcut(.delete, modifiers: [.command])
                    .disabled(!model.hasSelection)
                Divider()
                Menu("Starter Looks") {
                    ForEach(StarterTemplate.allCases) { t in Button(t.label) { model.applyTemplate(t) } }
                }
            }
            CommandMenu("Disc") {
                Button("Eject Disc") { model.ejectDisc() }.keyboardShortcut("j")
                    .disabled(model.connectedDrive == nil || model.isBurning || model.isEjecting)
                Button("Refresh Optical Drives") { model.refreshDrives(probe: true) }
                Divider()
                Button("Load Calibration Diagnostic") {
                    model.previewCalibrationDiagnostic(preset: .cmcmagBA5, shearTrimDeg: 0)
                }
                Button("Load 30s Calibration Spokes") { model.previewCalibrationSpokes() }
            }
            CommandGroup(after: .toolbar) {
                Button("Toggle Sidebar") { model.toggleSidebar() }
                    .keyboardShortcut("s", modifiers: [.control, .command])
                Button("Toggle Inspector") { model.toggleInspector() }
                    .keyboardShortcut("i", modifiers: [.option, .command])
                Divider()
                ForEach(Array(StudioMode.allCases.enumerated()), id: \.element) { i, mode in
                    Button(mode.label) { model.mode = mode }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
                Divider()
                Button("AI Disc Designer") { model.openDesignAgent() }.keyboardShortcut("k")
                Button("Multi-Agent Review") { model.openReviewPanel() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Reset Camera") { model.resetView() }.keyboardShortcut("0")
                Divider()
            }
        }
        Settings {
            ConnectionsSettingsView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        AppIconManager.shared.applyCurrentIcon()
        NSApp.activate(ignoringOtherApps: true)
        StudioSnapshotQA.runIfRequested()
    }

    /// Finder double-click / "Open With" / Dock drop: `.holodisc` projects
    /// open, everything else is imported into the open project.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { StudioModel.shared.importFiles(urls) }
    }

    /// Set when the user explicitly chooses "Quit Without Saving" after a failed flush.
    private var allowUnsavedTermination = false

    /// Unsaved edits are written before the app goes to the background and
    /// before it quits; the debounced auto-save covers everything between.
    func applicationWillResignActive(_ notification: Notification) {
        MainActor.assumeIsolated { _ = StudioModel.shared.saveNowSync() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let model = StudioModel.shared
            guard !model.saveNowSync() else { return .terminateNow }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Couldn’t save “\(model.documentName)” before quitting."
            alert.informativeText = (model.saveFailure ?? "The project couldn’t be written to disk.")
                + "\n\nUse Save As… to keep your changes somewhere else, or quit without saving them."
            alert.addButton(withTitle: "Save As…")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit Without Saving")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                model.saveProjectAs()
                return model.hasUnsavedChanges ? .terminateCancel : .terminateNow
            case .alertThirdButtonReturn:
                allowUnsavedTermination = true
                return .terminateNow
            default:
                return .terminateCancel
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            if !allowUnsavedTermination { _ = StudioModel.shared.saveNowSync() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Window title `Midnight Mixtape — Saved`. Isolated so edits don't re-evaluate the whole window.
private struct DocumentTitle: View {
    let model: StudioModel

    var body: some View {
        Color.clear.navigationTitle(model.windowTitle)
    }
}

struct ContentView: View {
    @Bindable var model: StudioModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 224, ideal: 248, max: 276)
        } detail: {
            DiscCanvas(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .inspector(isPresented: $model.showInspector) {
            InspectorView(model: model)
                .inspectorColumnWidth(min: 296, ideal: 310, max: 344)
                .toolbar {
                    if #available(macOS 26.0, *) {
                        ToolbarSpacer(.flexible, placement: .primaryAction)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        inspectorToggleButton
                    }
                }
        }
        .tint(Theme.accent)
        .toolbar { toolbar }
        .background { DocumentTitle(model: model) }
        .background { StudioKeyMonitor(model: model) }
        .sheet(isPresented: $model.showBurnSheet) { BurnSheetView(model: model) }
        .sheet(isPresented: $model.showMeshySheet) { MeshySheet(model: model) }
        .sheet(isPresented: $model.showDepthSheet) { DepthHologramSheet(model: model) }
        .sheet(isPresented: $model.showZoetropeSheet) { ZoetropeDecalSheetView(model: model) }
        .sheet(isPresented: $model.showOnboardingSheet) { AgentOnboardingSheet(model: model) }
        .task { model.maybeShowOnboardingOnFirstLaunch() }
        .alert("HoloDisc", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.undo() } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!model.canUndo)
            .help("Undo (⌘Z)")

            Button { model.redo() } label: {
                Label("Redo", systemImage: "arrow.uturn.forward")
            }
            .disabled(!model.canRedo)
            .help("Redo (⇧⌘Z)")
        }

        ToolbarItem(placement: .principal) {
            Picker("Mode", selection: $model.mode) {
                ForEach(StudioMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 248)
            .help("Design · Animate · Mixtape (⌘1 ⌘2 ⌘3)")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            DriveStatusMenu(model: model)

            Menu {
                Button { model.showZoetropeSheet = true } label: {
                    Label("Zoetrope Decal…", systemImage: "record.circle")
                }
                Button { model.exportISO() } label: {
                    Label("Export .iso…", systemImage: "square.and.arrow.down")
                }
                Button { model.openSavedAssets() } label: {
                    Label("Saved 3D Assets…", systemImage: "tray.full")
                }
                .disabled(model.isGenerating)
                Divider()
                Button { model.showOnboardingSheet = true } label: {
                    Label("Connect Agents…", systemImage: "sparkles")
                }
                Button { openSettings() } label: {
                    Label("Connections & Models…", systemImage: "gearshape")
                }
            } label: {
                Label("Tools", systemImage: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .help("Zoetrope Decal, Export ISO, and Agents")

            Button { model.showBurnSheet = true } label: {
                HStack(spacing: 5) {
                    Text("Burn Disc")
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .help("Burn Disc to BD-R Drive (⌘B)")
        }

        if !model.showInspector {
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible, placement: .primaryAction)
            }

            ToolbarItem(placement: .primaryAction) {
                inspectorToggleButton
            }
        }
    }

    private var inspectorToggleButton: some View {
        Button { model.toggleInspector() } label: {
            Label("Inspector", systemImage: "sidebar.trailing")
        }
        .help(model.showInspector ? "Hide Inspector (⌥⌘I)" : "Show Inspector (⌥⌘I)")
    }
}

// MARK: - Window-Level Keyboard Monitor (Space / Delete outside text fields)

/// Handles `Space` (toggle spin/rock) and `Delete`/`⌫` (delete selected layer)
/// cleanly without ever intercepting keystrokes while typing in text inputs or sheets.
private struct StudioKeyMonitor: NSViewRepresentable {
    let model: StudioModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(for: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.model = model
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    @MainActor final class Coordinator {
        var model: StudioModel
        private var monitor: Any?
        private weak var hostView: NSView?

        init(model: StudioModel) { self.model = model }

        func install(for view: NSView) {
            hostView = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window = hostView?.window, window.isKeyWindow, window.attachedSheet == nil else {
                return event
            }
            if let responder = window.firstResponder,
               responder is NSTextView || responder is NSTextField {
                return event
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods == .command, event.keyCode == 0 { // ⌘A
                if model.mode == .design, !model.project.layers.isEmpty {
                    model.selectAllLayers()
                    return nil
                }
                return event
            }
            guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
                return event
            }
            switch event.keyCode {
            case 49: // Space
                model.togglePlayback()
                return nil
            case 51, 117: // Delete / Forward Delete
                if model.mode == .design, model.hasSelection {
                    model.deleteSelection()
                    return nil
                }
                return event
            case 53: // Escape
                if model.mode == .design, model.hasSelection {
                    model.clearSelection()
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }
}

// MARK: - Drive Status Toolbar Menu

/// Quiet optical-drive status in the toolbar: status dot + concise label,
/// with full drive details, probe summary, Refresh, and Eject in its menu.
struct DriveStatusMenu: View {
    @Bindable var model: StudioModel

    private var tone: Color {
        if model.driveProbe?.ready == true && !model.selectedDrive.isVirtual { return Theme.ok }
        if model.connectedDrive != nil { return model.isProbingDrive ? Theme.accent : Theme.warn }
        return Theme.textFaint
    }

    private var label: String {
        guard let drive = model.connectedDrive else { return "No Drive" }
        if model.isEjecting { return "Ejecting…" }
        if model.isBurning { return "Burning…" }
        if model.isProbingDrive { return "Checking…" }
        if model.driveProbe?.ready == true && !model.selectedDrive.isVirtual { return "BD-R Ready" }
        return drive.bsdName == nil && model.driveProbe == nil ? "Drive Empty" : "Check Disc"
    }

    private var probeSummary: String {
        if model.isProbingDrive { return "Checking disc…" }
        if let probe = model.driveProbe {
            if probe.ready { return "Blank \(probe.profileName) · ready to burn" }
            var issues: [String] = [probe.profileName]
            if !probe.isBlank { issues.append("not blank") }
            if !probe.zeroSpareAreas { issues.append("spare areas") }
            if probe.trackStartLBA != 0 { issues.append("track not at LBA 0") }
            if !probe.nwaValid || probe.nextWritableAddress != 0 { issues.append("not writable from LBA 0") }
            if !probe.isSingleLayerCapacity { issues.append("not 25 GB single-layer") }
            return issues.joined(separator: " · ")
        }
        return model.driveProbeError ?? "Not probed yet"
    }

    private var helpText: String {
        guard let drive = model.connectedDrive else {
            return "No optical drive connected · burns run as a Virtual Dry-Run"
        }
        return "\(drive.displayName) · \(probeSummary)"
    }

    var body: some View {
        Menu {
            if let drive = model.connectedDrive {
                Text(drive.displayName)
                Text(drive.detail)
                Text(probeSummary)
            } else {
                Text("No optical drive connected")
                Text("Connect a USB BD-R burner (e.g. BU40N)")
            }
            Divider()
            Button("Refresh Drives") { model.refreshDrives(probe: true) }
            Button("Eject Disc") { model.ejectDisc() }
                .disabled(model.connectedDrive == nil || model.isBurning || model.isEjecting)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(tone)
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(helpText)
        .accessibilityLabel("Optical drive status: \(label)")
    }
}
