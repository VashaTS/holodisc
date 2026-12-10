import AppKit
import HoloDiscCore
import SwiftUI
import UniformTypeIdentifiers

/// Meshy text / image → 3D model generation with live progress, thumbnail preview,
/// one-click add, and access to previously saved 3D assets.
struct MeshySheet: View {
    @Bindable var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @State private var imageTargeted = false

    var body: some View {
        let meshy = model.meshy
        let saved = meshy.mode == .saved
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.accent.opacity(0.15))
                    Image(systemName: saved ? "tray.full" : "cube.transparent")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(saved ? "Saved 3D Assets" : "AI 3D Model")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(saved ? "Depth holograms and 3D models saved on this Mac" : "Generate sculptural 3D meshes with Meshy")
                        .font(Theme.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !saved {
                    StatusPill(
                        text: meshy.credentialSource == .missing ? "Key resolves on first use" : meshy.credentialSource.label,
                        symbol: "key",
                        tone: meshy.credentialSource == .missing ? .neutral : .ok
                    )
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 15)

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                SegmentedRow(
                    title: "Mode",
                    selection: Bindable(meshy).mode,
                    options: MeshyStudio.Mode.allCases.map { ($0, $0.rawValue) }
                )
                .disabled(meshy.isWorking)

                if saved {
                    ScrollView(.vertical) {
                        SavedAssetsList(model: model)
                    }
                    .frame(minHeight: 280, idealHeight: 380, maxHeight: 460)
                } else {
                    generator
                }
            }
            .padding(20)

            Divider()

            footerBar
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(width: 560)
    }

    @ViewBuilder private var generator: some View {
        let meshy = model.meshy
        if meshy.mode == .image {
            imageDrop
        } else {
            TextField("Describe one sculptural object — e.g. chrome koi fish, coiled", text: Bindable(meshy).prompt, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            Toggle("Refine with PBR textures (slower)", isOn: Bindable(meshy).refineWithPBR)
                .font(Theme.label)
        }

        FieldGroup("Mesh Topology") {
            SegmentedRow(
                title: "Topology",
                selection: Bindable(meshy).modelType,
                options: MeshyModelType.allCases.map { ($0, $0.label) }
            )
        }

        result

        Toggle("Include 3D model file in /3D/ folder on disc", isOn: Bindable(meshy).includeOnDisc)
            .font(Theme.label)
    }

    private var footerBar: some View {
        let meshy = model.meshy
        return HStack(spacing: 10) {
            if meshy.isWorking {
                Button("Cancel Generation") { meshy.cancel() }
            }
            Spacer()
            Button(meshy.mode == .saved ? "Done" : "Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)

            if meshy.mode != .saved {
                if let file = meshy.modelFile, !meshy.isWorking {
                    Button {
                        model.importModel(file, includeOnDisc: meshy.includeOnDisc)
                        dismiss()
                    } label: {
                        Label("Add to Disc", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                }
                Button {
                    meshy.generate { _ in }
                } label: {
                    Label("Generate", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .tint(meshy.modelFile == nil ? Theme.accent : Theme.surfaceElevated)
                .disabled(meshy.isWorking || !canGenerate)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var canGenerate: Bool {
        switch model.meshy.mode {
        case .text: !model.meshy.prompt.trimmingCharacters(in: .whitespaces).isEmpty
        case .image: model.meshy.imageURL != nil
        case .saved: false
        }
    }

    private var imageDrop: some View {
        let meshy = model.meshy
        return Button {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.png, .jpeg]
            if panel.runModal() == .OK { meshy.imageURL = panel.url }
        } label: {
            HStack(spacing: 12) {
                if let url = meshy.imageURL, let image = NSImage(contentsOf: url) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(url.lastPathComponent).font(Theme.labelMedium)
                } else {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 24))
                        .foregroundStyle(imageTargeted ? Theme.accent : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Drop a PNG or JPEG, or click to choose")
                            .font(Theme.labelMedium)
                            .foregroundStyle(.primary)
                        Text("Single subject on a clean background produces the cleanest mesh")
                            .font(Theme.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(
                imageTargeted ? Theme.accent.opacity(0.14) : Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(imageTargeted ? Theme.accent : Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $imageTargeted) { providers in
            Task {
                if let url = await StudioModel.urls(from: providers).first(where: {
                    ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased())
                }) { meshy.imageURL = url }
            }
            return true
        }
    }

    @ViewBuilder private var result: some View {
        let meshy = model.meshy
        if meshy.phase != .idle || meshy.thumbnail != nil {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceSubtle)
                    if let thumb = meshy.thumbnail {
                        AsyncImage(url: thumb) { image in image.resizable().scaledToFit() } placeholder: { ProgressView() }
                    } else {
                        Image(systemName: "cube.transparent")
                            .font(.system(size: 26))
                            .foregroundStyle(Theme.textFaint)
                    }
                }
                .frame(width: 92, height: 92)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    if case .failed(let message) = meshy.phase {
                        Text(message)
                            .font(Theme.label)
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(meshy.stage)
                            .font(Theme.labelMedium)
                            .foregroundStyle(.secondary)
                    }
                    if let p = meshy.progress {
                        ProgressView(value: p).tint(Theme.accent)
                        Text("\(Int(p * 100))%")
                            .font(Theme.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .studioGroupSurface(cornerRadius: 12)
        }
    }
}

// MARK: - Native macOS Two-Column Settings Scene (⌘,)

enum SettingsCategory: String, CaseIterable, Identifiable {
    case agents
    case aiServices
    case models
    case opticalDrive
    case appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: "Agents"
        case .aiServices: "AI & APIs"
        case .models: "Depth Models"
        case .opticalDrive: "Optical Drive"
        case .appearance: "Appearance"
        }
    }

    var symbol: String {
        switch self {
        case .agents: "sparkles"
        case .aiServices: "key"
        case .models: "cube.transparent"
        case .opticalDrive: "opticaldisc"
        case .appearance: "paintbrush"
        }
    }
}

/// Native two-column macOS Settings window (`⌘,`) with left-hand category tabs
/// and a grouped `Form` detail column for Agents, AI & APIs, Depth Models,
/// Optical Drive preferences, and App Icon appearance.
struct ConnectionsSettingsView: View {
    @Bindable var model: StudioModel
    @State private var selectedCategory: SettingsCategory
    @State private var meshyKey = ""
    @State private var gatewayKey = ""
    @State private var geminiKey = ""

    init(model: StudioModel, initialCategory: SettingsCategory = .agents) {
        self.model = model
        self._selectedCategory = State(initialValue: initialCategory)
    }

    var body: some View {
        let account = model.account
        let meshy = model.meshy
        let depth = model.depth
        let subs = model.subscriptions

        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(SettingsCategory.allCases) { category in
                    SettingsCategoryTabRow(
                        category: category,
                        isSelected: selectedCategory == category
                    ) {
                        selectedCategory = category
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .frame(width: 176)
            .frame(maxHeight: .infinity, alignment: .topLeading)

            Divider()

            Form {
                switch selectedCategory {
                case .agents:
                    agentsSection
                case .aiServices:
                    aiServicesSections
                case .models:
                    depthModelsSection
                case .opticalDrive:
                    opticalDriveSection
                case .appearance:
                    AppIconPickerSection()
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 700, height: 520)
        .tint(Theme.accent)
        .onAppear {
            subs.refreshAll()
            meshy.checkCredential()
            depth.checkCredential()
            depth.checkGatewayCredential()
            depth.refreshModels()
            Task { await account.refresh() }
        }
    }

    @ViewBuilder
    private var agentsSection: some View {
        let account = model.account
        let subs = model.subscriptions
        Section {
            ForEach(AgentSubscriptionProvider.allCases) { provider in
                AgentProviderRow(model: model, provider: provider)
            }
            HStack {
                Button("Connect Agents Guide…") {
                    model.showOnboardingSheet = true
                }
                .controlSize(.small)
                Spacer()
                Button(subs.refreshing ? "Checking…" : "Refresh All") {
                    subs.refreshAll()
                    Task { await account.refresh() }
                }
                .controlSize(.small)
                .disabled(subs.refreshing)
            }
            if let notice = subs.actionNotice {
                Text(notice)
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Agents")
        } footer: {
            Text("One connection powers AI Disc Designer, Mixtape Curator, and Multi-Agent Pre-Burn Review. Codex works with either the local Codex CLI or direct OpenAI sign-in.")
        }
    }

    @ViewBuilder
    private var aiServicesSections: some View {
        let meshy = model.meshy
        let depth = model.depth
        Section {
            LabeledContent("Vercel AI Gateway") {
                HStack(spacing: 8) {
                    StatusPill(
                        text: depth.gatewayCredentialSource.label,
                        symbol: "network",
                        tone: depth.gatewayCredentialSource == .missing
                            ? (depth.credentialSource == .missing ? .warn : .neutral)
                            : .ok
                    )
                    Button("Check") { depth.checkGatewayCredential() }
                        .controlSize(.small)
                }
            }
            HStack(spacing: 8) {
                SecureField("Paste Vercel AI Gateway key", text: $gatewayKey)
                Button("Save") {
                    if depth.saveGatewayKey(gatewayKey) { gatewayKey = "" }
                }
                .controlSize(.small)
                .disabled(gatewayKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if depth.gatewayCredentialSource == .saved {
                    Button("Forget") { depth.forgetGatewayKey() }
                        .controlSize(.small)
                }
            }
            Toggle("Prefer AI Gateway for Prompt → 3D", isOn: Bindable(depth).preferGateway)
            if let error = depth.gatewayKeyError {
                Text(error).font(Theme.caption).foregroundStyle(Theme.warn)
            }

            LabeledContent("Gemini Direct Key") {
                HStack(spacing: 8) {
                    StatusPill(
                        text: depth.credentialSource.label,
                        symbol: "key",
                        tone: depth.credentialSource == .missing
                            ? (depth.gatewayCredentialSource == .missing ? .warn : .neutral)
                            : .ok
                    )
                    Button("Check") {
                        depth.checkCredential()
                        model.designAgent.checkCredentials(meshy: model.meshy)
                    }
                    .controlSize(.small)
                }
            }
            HStack(spacing: 8) {
                SecureField("Paste Gemini API key", text: $geminiKey)
                Button("Save") {
                    if depth.saveKey(geminiKey) {
                        geminiKey = ""
                        model.designAgent.checkCredentials(meshy: model.meshy)
                    }
                }
                .controlSize(.small)
                .disabled(geminiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if depth.credentialSource == .saved {
                    Button("Forget") {
                        depth.forgetKey()
                        model.designAgent.checkCredentials(meshy: model.meshy)
                    }
                    .controlSize(.small)
                }
            }
            if let error = depth.keyError {
                Text(error).font(Theme.caption).foregroundStyle(Theme.warn)
            }
        } header: {
            Text("Gemini & Image Generation")
        } footer: {
            Text("Shared by Photo → 3D Hologram and AI Disc Designer. Keys resolve from GEMINI_API_KEY / GOOGLE_API_KEY / AI_GATEWAY_API_KEY or local Settings storage (0600) and are never displayed.")
        }

        Section {
            LabeledContent("Status") {
                HStack(spacing: 8) {
                    StatusPill(
                        text: meshy.credentialSource.label,
                        symbol: "key",
                        tone: meshy.credentialSource == .missing ? .warn : .ok
                    )
                    Button("Check") { meshy.checkCredential() }
                        .controlSize(.small)
                }
            }
            HStack(spacing: 8) {
                SecureField("Paste Meshy API key", text: $meshyKey)
                Button("Save") {
                    meshy.saveKey(meshyKey)
                    meshyKey = ""
                }
                .controlSize(.small)
                .disabled(meshyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if meshy.credentialSource == .saved {
                    Button("Forget") { meshy.forgetKey() }
                        .controlSize(.small)
                }
            }
        } header: {
            Text("Meshy 3D")
        } footer: {
            Text("Generates sculptural 3D meshes from text or photos. Resolves from MESHY_API_KEY or local Settings storage (0600).")
        }
    }

    @ViewBuilder
    private var depthModelsSection: some View {
        let depth = model.depth
        Section {
            if DepthPro2Engine.isSupported {
                ForEach(DepthPro2Variant.allCases) { variant in
                    depthModelRow(variant)
                }
            } else {
                StatusPill(
                    text: "Requires Apple silicon and macOS 15 or later",
                    symbol: "exclamationmark.triangle.fill",
                    tone: .warn
                )
            }
            if let error = depth.labError {
                Text(error).font(Theme.caption).foregroundStyle(Theme.warn)
            }
        } header: {
            Text("On-Device Depth Pro 2")
        } footer: {
            Text("Apple Depth Pro 2 estimates 3D depth locally via Core ML. Nothing is uploaded. Weights are subject to the Apple ML Research Model license.")
        }
    }

    @ViewBuilder
    private var opticalDriveSection: some View {
        Section {
            LabeledContent("Connected Drive") {
                HStack(spacing: 8) {
                    Text(model.connectedDrive?.displayName ?? "No drive detected")
                        .foregroundStyle(.secondary)
                    Button("Refresh") { model.refreshDrives(probe: true) }
                        .controlSize(.small)
                }
            }
            Picker("Default BD-R Media Stock", selection: Binding(
                get: { model.project.mediaPreset },
                set: { model.setMediaPreset($0) }
            )) {
                ForEach(BluRayMediaPreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            Toggle("Smart Trim Outer Blank Ring on Full Discs", isOn: Binding(
                get: { model.project.trimUnusedOuterMargin },
                set: { model.setTrimUnusedOuterMargin($0) }
            ))
        } header: {
            Text("Optical Drive")
        } footer: {
            Text("Per-spindle spiral straightness calibration is saved automatically for each BD-R media stock.")
        }
    }

    private func depthModelRow(_ variant: DepthPro2Variant) -> some View {
        let depth = model.depth
        let ready = depth.readyVariants.contains(variant)
        return LabeledContent(variant.sizeLabel) {
            HStack(spacing: 8) {
                if let fraction = depth.modelDownloads[variant] {
                    ProgressView(value: min(1, max(0, fraction)))
                        .tint(Theme.accent)
                        .frame(width: 110)
                    Text("\(Int(fraction * 100))%")
                        .font(Theme.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                    Button("Cancel") { depth.cancelDownload(variant) }
                        .controlSize(.small)
                } else {
                    StatusPill(
                        text: ready ? "Ready" : "Not downloaded",
                        symbol: ready ? "checkmark.circle.fill" : nil,
                        tone: ready ? .ok : .neutral
                    )
                    if ready {
                        Button("Remove") { depth.removeModel(variant) }
                            .controlSize(.small)
                    } else {
                        Button("Download") { depth.downloadModel(variant) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

private struct SettingsCategoryTabRow: View {
    let category: SettingsCategory
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: category.symbol)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Theme.accent : .secondary)
                    .frame(width: 18)
                Text(category.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? Theme.accent.opacity(0.18)
                    : (hovered ? Theme.surfaceSubtle : .clear),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
