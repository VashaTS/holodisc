import AppKit
import HoloDiscCore
import SwiftUI
import UniformTypeIdentifiers

/// Meshy text / image → 3D model generation with live progress, thumbnail preview,
/// one-click add, and access to previously saved 3D assets.
struct MeshySheet: View {
    @Bindable var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @State private var imageTargeted = false
    @FocusState private var promptFocused: Bool

    var body: some View {
        let meshy = model.meshy
        let saved = meshy.mode == .saved
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(saved ? "Saved 3D Assets" : "3D Model")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer()

                Picker("Mode", selection: Bindable(meshy).mode) {
                    ForEach(MeshyStudio.Mode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                .disabled(meshy.isWorking)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    if saved {
                        SavedAssetsList(model: model)
                    } else {
                        generator
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footerBar
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(width: 560, height: 540)
        .onAppear {
            if model.meshy.mode == .text { promptFocused = true }
        }
    }

    @ViewBuilder private var generator: some View {
        let meshy = model.meshy
        if meshy.mode == .image {
            imageDrop
        } else {
            TextField(
                "Describe one sculptural object — e.g. chrome koi fish, coiled",
                text: Bindable(meshy).prompt,
                axis: .vertical
            )
            .font(.system(size: 13))
            .lineLimit(2...8)
            .textFieldStyle(.plain)
            .padding(12)
            .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(promptFocused ? Theme.accent.opacity(0.75) : Theme.hairline, lineWidth: 1)
            )
            .focused($promptFocused)
            .disabled(meshy.isWorking)
            .accessibilityLabel("3D model prompt")

            Toggle("Refine with PBR textures (slower)", isOn: Bindable(meshy).refineWithPBR)
                .font(Theme.label)
        }

        FieldGroup(
            "Mesh Topology",
            help: MeshyModelType.allCases
                .map { "\($0.label): \($0.tooltip)." }
                .joined(separator: "\n\n")
        ) {
            SegmentedRow(
                title: "Topology",
                selection: Bindable(meshy).modelType,
                options: MeshyModelType.allCases.map { ($0, $0.label) }
            )
        }

        result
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
                        meshy.generate { _ in }
                    } label: {
                        Label("Regenerate", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canGenerate)

                    Button {
                        model.importModel(file)
                        dismiss()
                    } label: {
                        Label("Add to Disc", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button {
                        meshy.generate { _ in }
                    } label: {
                        Label("Generate", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(meshy.isWorking || !canGenerate)
                    .keyboardShortcut(.defaultAction)
                }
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
        return HStack(spacing: 10) {
            Button {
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
                        Text(url.lastPathComponent)
                            .font(Theme.labelMedium)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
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
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(meshy.isWorking)

            if meshy.imageURL != nil {
                Button {
                    meshy.imageURL = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(meshy.isWorking)
                .accessibilityLabel("Remove image")
            }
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
                        if meshy.credentialSource == .missing
                            || message.localizedCaseInsensitiveContains("API key")
                            || message.localizedCaseInsensitiveContains("Settings") {
                            Button {
                                model.settingsCategory = .aiServices
                                openSettings()
                            } label: {
                                Label("Open AI & APIs Settings", systemImage: "key")
                            }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                        }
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
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents: "Agents"
        case .aiServices: "AI & APIs"
        case .models: "Depth Models"
        case .opticalDrive: "Optical Drive"
        case .appearance: "Appearance"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .agents: "sparkles"
        case .aiServices: "key"
        case .models: "cube.transparent"
        case .opticalDrive: "opticaldisc"
        case .appearance: "paintbrush"
        case .about: "info.circle"
        }
    }
}

/// Native two-column macOS Settings window (`⌘,`) with left-hand category tabs
/// and a grouped `Form` detail column for Agents, AI & APIs, Depth Models,
/// Optical Drive preferences, and App Icon appearance.
struct ConnectionsSettingsView: View {
    @Bindable var model: StudioModel
    @State private var meshyKey = ""
    @State private var gatewayKey = ""
    @State private var geminiKey = ""

    init(model: StudioModel, initialCategory: SettingsCategory? = nil) {
        self.model = model
        if let initialCategory {
            model.settingsCategory = initialCategory
        }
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
                        isSelected: model.settingsCategory == category
                    ) {
                        model.settingsCategory = category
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
                switch model.settingsCategory {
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
                case .about:
                    aboutSection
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
                Button(subs.refreshing ? "Checking…" : "Refresh") {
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
            Text("Powers AI Disc Designer, Mixtape Curator, and Multi-Agent Pre-Burn Review.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder
    private var aiServicesSections: some View {
        let meshy = model.meshy
        let depth = model.depth
        Section {
            APIKeySettingsRow(
                label: "Vercel AI Gateway",
                isConfigured: depth.gatewayCredentialSource != .missing,
                isSavedLocally: depth.gatewayCredentialSource == .saved,
                sourceLabel: depth.gatewayCredentialSource.label,
                draft: $gatewayKey,
                error: depth.gatewayKeyError,
                onSave: {
                    if depth.saveGatewayKey(gatewayKey) { gatewayKey = "" }
                },
                onRemove: { depth.forgetGatewayKey() }
            )

            APIKeySettingsRow(
                label: "Gemini",
                isConfigured: depth.credentialSource != .missing,
                isSavedLocally: depth.credentialSource == .saved,
                sourceLabel: depth.credentialSource.label,
                draft: $geminiKey,
                error: depth.keyError,
                onSave: {
                    if depth.saveKey(geminiKey) {
                        geminiKey = ""
                        model.designAgent.checkCredentials(meshy: model.meshy)
                    }
                },
                onRemove: {
                    depth.forgetKey()
                    model.designAgent.checkCredentials(meshy: model.meshy)
                }
            )

            if depth.gatewayCredentialSource != .missing && depth.credentialSource != .missing {
                Toggle("Prefer Vercel AI Gateway", isOn: Bindable(depth).preferGateway)
            }
        } header: {
            Text("Image & Depth")
        } footer: {
            Text("Used by Photo → 3D Hologram and AI Disc Designer. Stored locally on this Mac and never displayed.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }

        Section {
            APIKeySettingsRow(
                label: "Meshy API Key",
                isConfigured: meshy.credentialSource != .missing,
                isSavedLocally: meshy.credentialSource == .saved,
                sourceLabel: meshy.credentialSource.label,
                draft: $meshyKey,
                error: nil,
                onSave: {
                    meshy.saveKey(meshyKey)
                    meshyKey = ""
                },
                onRemove: { meshy.forgetKey() }
            )
        } header: {
            Text("Meshy 3D")
        } footer: {
            Text("Generates 3D meshes from text or photos. Stored locally on this Mac and never displayed.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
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
            Text("On-Device Depth Anything V2")
        } footer: {
            Text("Depth Anything V2 (Apache 2.0) estimates 3D depth locally via Core ML. Nothing is uploaded. Weights download on demand from Hugging Face.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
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
            LabeledContent("Recommended Hardware") {
                Link("holodisc.app/#hardware", destination: URL(string: "https://www.holodisc.app/#hardware")!)
            }
        } header: {
            Text("Optical Drive")
        }
    }

    @ViewBuilder
    private var aboutSection: some View {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        Section {
            HStack(alignment: .center, spacing: 14) {
                if let icon = AppIconManager.shared.image(for: AppIconManager.shared.selected) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                } else {
                    Image(systemName: "opticaldisc")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 56, height: 56)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("HoloDisc")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("v\(shortVersion) (\(buildNumber))")
                            .font(Theme.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text("Made by Cosmo Scharf — independent designer, engineer, and artist building creative tools, spatial media, and physical optical artifacts.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)

            HStack(spacing: 10) {
                Button {
                    if let url = URL(string: "https://buymeacoffee.com/cosmoscharf") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.large)

                Button {
                    if let url = URL(string: "https://cosmoscharf.com") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("Portfolio", systemImage: "safari")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        } header: {
            Text("About HoloDisc")
        }

        Section {
            LabeledContent("Hardware Guide") {
                Link("holodisc.app/#hardware", destination: URL(string: "https://www.holodisc.app/#hardware")!)
            }
            LabeledContent("Source Code") {
                Link("github.com/blosmo/holodisc", destination: URL(string: "https://github.com/blosmo/holodisc")!)
            }
            LabeledContent("X") {
                Link("@cosmoscharf", destination: URL(string: "https://x.com/cosmoscharf")!)
            }
        } header: {
            Text("Links")
        } footer: {
            Text("HoloDisc is free, open-source software built for macOS.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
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
                } else if ready {
                    StatusPill(
                        text: "Ready",
                        symbol: "checkmark.circle.fill",
                        tone: .ok
                    )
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

private struct APIKeySettingsRow: View {
    let label: String
    let isConfigured: Bool
    let isSavedLocally: Bool
    let sourceLabel: String
    @Binding var draft: String
    let error: String?
    let onSave: () -> Void
    let onRemove: () -> Void
    @State private var isEditing = false

    private var trimmedEmpty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                if isConfigured && !isEditing {
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Theme.ok)
                                .frame(width: 6, height: 6)
                            Text(sourceLabel)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        if isSavedLocally {
                            Button("Replace") { isEditing = true }
                                .controlSize(.small)
                            Button("Remove") { onRemove() }
                                .controlSize(.small)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        SecureField("", text: $draft, prompt: Text("Paste API key"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .frame(width: 200)
                            .onSubmit {
                                guard !trimmedEmpty else { return }
                                onSave()
                                isEditing = false
                            }
                        Button("Save") {
                            onSave()
                            isEditing = false
                        }
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(trimmedEmpty)
                        if isEditing {
                            Button("Cancel") {
                                draft = ""
                                isEditing = false
                            }
                            .controlSize(.small)
                            .fixedSize()
                        }
                    }
                }
            }

            if let error {
                Text(error)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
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
