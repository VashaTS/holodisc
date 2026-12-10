import AppKit
import HoloDiscCore
import Observation
import SwiftUI

/// Top-level trailing inspector panel switch (`Inspector` / `Designer` / `Review`).
enum InspectorPanelTab: String, CaseIterable, Identifiable {
    case inspector, agent, review
    var id: String { rawValue }
    var label: String {
        switch self {
        case .inspector: "Inspector"
        case .agent: "Designer"
        case .review: "Review"
        }
    }
    var symbol: String {
        switch self {
        case .inspector: "slider.horizontal.3"
        case .agent: "sparkles"
        case .review: "checkmark.shield"
        }
    }
}

// MARK: - Observable agent controller

@MainActor
@Observable
final class DesignAgentStudio {
    struct DeferredJob: Identifiable, Equatable {
        enum State: Equatable {
            case queued
            case running(String)
            case done
            case failed(String)
        }

        let request: DeferredAssetRequest
        var state: State = .queued

        var id: UUID { request.id }

        var kindLabel: String {
            switch request {
            case .depth3D: "Depth 3D"
            case .meshy3D: "Meshy 3D"
            case .prismLayers: "Prism 3-Layer"
            }
        }

        var symbol: String {
            switch request {
            case .depth3D: "square.3.layers.3d.down.forward"
            case .meshy3D: "cube.transparent"
            case .prismLayers: "sparkles.rectangle.stack"
            }
        }
    }

    struct Entry: Identifiable, Equatable {
        let id: UUID
        let role: DiscDesignMessage.Role
        var text: String
        var badges: [String]
        var warnings: [String]
        var backendLabel: String?
        var didChange: Bool
        var error: String?
        var jobs: [DeferredJob]

        init(id: UUID = UUID(), role: DiscDesignMessage.Role, text: String, badges: [String] = [],
             warnings: [String] = [], backendLabel: String? = nil, didChange: Bool = false, error: String? = nil,
             jobs: [DeferredJob] = []) {
            self.id = id
            self.role = role
            self.text = text
            self.badges = badges
            self.warnings = warnings
            self.backendLabel = backendLabel
            self.didChange = didChange
            self.error = error
            self.jobs = jobs
        }
    }

    var prompt = ""
    var preferredBackend: DiscDesignBackend = .auto
    /// When true and the disc has layers, renders optical multi-angle & anaglyph/depth PNGs
    /// and passes them to the Designer agent so it sees the live hologram before editing.
    /// Defaults to false so quick layout/text edits skip extra image-rendering & vision tool round trips.
    var attachVisualAnalysis = false
    private(set) var entries: [Entry] = []
    private(set) var history: [DiscDesignMessage] = []
    private(set) var busy = false
    private(set) var busyStage = "Designing…"
    private(set) var busyStartedAt: Date?
    private(set) var streamedCharacters = 0
    private(set) var geminiSource: GeminiCredentialSource = GeminiCredentialStore.shared.cachedSource
    var keyError: String?

    private var planTask: Task<Void, Never>?
    private var jobTasks: [UUID: Task<Void, Never>] = [:]

    var hasActiveJobs: Bool {
        entries.contains { entry in
            entry.jobs.contains { job in
                switch job.state {
                case .queued, .running: true
                case .done, .failed: false
                }
            }
        }
    }

    func isConfigured(account: ChatGPTAccount, subscriptions: AgentSubscriptionsStudio? = nil) -> Bool {
        switch preferredBackend {
        case .antigravity: subscriptions?.isConnected(.antigravity) ?? false
        case .codex: (subscriptions?.isConnected(.codex) ?? false) || account.connected
        case .claude: subscriptions?.isConnected(.claude) ?? false
        case .chatGPT: account.connected || (subscriptions?.isConnected(.codex) ?? false)
        case .gemini: geminiSource != .missing
        case .auto:
            !(subscriptions?.connectedProviders.isEmpty ?? true)
                || account.connected
                || geminiSource != .missing
        }
    }

    func activeBackendLabel(account: ChatGPTAccount, subscriptions: AgentSubscriptionsStudio? = nil) -> String {
        switch preferredBackend {
        case .antigravity: return (subscriptions?.isConnected(.antigravity) ?? false) ? "Antigravity" : "Antigravity · Connect"
        case .codex, .chatGPT:
            return ((subscriptions?.isConnected(.codex) ?? false) || account.connected) ? "Codex" : "Codex · Connect"
        case .claude: return (subscriptions?.isConnected(.claude) ?? false) ? "Claude" : "Claude · Connect"
        case .gemini: return geminiSource != .missing ? "Gemini" : "Gemini · Add key"
        case .auto:
            if let first = subscriptions?.connectedProviders.first { return first.displayName }
            if account.connected { return "Codex" }
            if geminiSource != .missing { return "Gemini" }
            return "Connect AI"
        }
    }

    func checkCredentials(meshy: MeshyStudio, subscriptions: AgentSubscriptionsStudio? = nil) {
        meshy.checkCredential()
        subscriptions?.refreshAll()
        Task {
            let source = await Task.detached(priority: .utility) {
                (try? GeminiCredentialStore.shared.resolve())?.source ?? .missing
            }.value
            geminiSource = source
        }
    }

    func saveGeminiKey(_ key: String) {
        keyError = nil
        do {
            try GeminiCredentialStore.shared.save(key)
            geminiSource = .saved
        } catch {
            keyError = (error as? LocalizedError)?.errorDescription ?? "Could not save Gemini key."
        }
    }

    func forgetGeminiKey() {
        keyError = nil
        GeminiCredentialStore.shared.forget()
        geminiSource = .missing
    }

    func send(_ overridePrompt: String? = nil, model: StudioModel) {
        let raw = (overridePrompt ?? prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !busy else { return }
        if overridePrompt == nil { prompt = "" }

        entries.append(Entry(role: .user, text: raw))
        busy = true
        busyStartedAt = Date()
        let backendLabel = activeBackendLabel(account: model.account, subscriptions: model.subscriptions)
            .split(separator: "·").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? "AI"
        busyStage = (attachVisualAnalysis && !model.project.layers.isEmpty)
            ? "Rendering disc preview…"
            : "Thinking with \(backendLabel)…"
        streamedCharacters = 0

        let projectCopy = model.project
        let fieldCopy = model.field
        let useVision = attachVisualAnalysis && !projectCopy.layers.isEmpty
        let historySnapshot = history
        let preferred = preferredBackend
        let client = makeClient(model: model)
        let capabilities = DiscDesignCapabilities(
            depth3D: geminiSource != .missing || model.depth.gatewayCredentialSource != .missing,
            meshy3D: model.meshy.credentialSource != .missing
        )

        planTask?.cancel()
        planTask = Task {
            defer {
                busy = false
                busyStartedAt = nil
                busyStage = "Designing…"
                streamedCharacters = 0
                planTask = nil
            }
            var visualPack: HologramReviewPack?
            defer {
                if let dir = visualPack?.directoryURL {
                    try? FileManager.default.removeItem(at: dir)
                }
            }
            do {
                if useVision {
                    visualPack = await Task.detached(priority: .userInitiated) {
                        let resolvedField: HologramField
                        if fieldCopy.radialBins >= 120 && fieldCopy.angularBins >= 512 {
                            resolvedField = fieldCopy
                        } else {
                            resolvedField = MultiviewProjector.project(
                                projectCopy,
                                options: MultiviewProjector.Options(radialBins: 160, angularBins: 768, rasterSize: 384)
                            )
                        }
                        return try? HologramReviewRenderer.renderReviewPack(
                            project: projectCopy, field: resolvedField, panelSize: 320
                        )
                    }.value
                    try Task.checkCancellation()
                    busyStage = "Thinking with \(backendLabel)…"
                }
                let snapshot = DiscProjectSnapshot(projectCopy, opticalMetrics: visualPack?.metrics)
                let turn = try await client.plan(
                    prompt: raw,
                    snapshot: snapshot,
                    history: historySnapshot,
                    backend: preferred,
                    capabilities: capabilities,
                    visualPack: visualPack
                ) { delta in
                    await MainActor.run { self.streamedCharacters += delta.count }
                }
                try Task.checkCancellation()
                geminiSource = GeminiCredentialStore.shared.cachedSource
                let report = model.applyDesignPlan(turn.plan)
                appendHistory(user: raw, assistant: turn.plan.historyJSON(engineNotes: report.warnings))
                let jobs = report.deferredAssets.map { DeferredJob(request: $0) }
                var badges = report.badges
                if visualPack != nil { badges.insert("visual analysis", at: 0) }
                let entry = Entry(
                    role: .assistant,
                    text: report.summary,
                    badges: badges,
                    warnings: report.warnings,
                    backendLabel: turn.backend.label,
                    didChange: report.didChange,
                    jobs: jobs
                )
                entries.append(entry)
                for request in report.deferredAssets {
                    startJob(entryID: entry.id, request: request, model: model)
                }
            } catch is CancellationError {
            } catch {
                if error is ChatGPTPlanError { model.account.noteFailure(error) }
                geminiSource = GeminiCredentialStore.shared.cachedSource
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                entries.append(Entry(role: .assistant, text: "", error: message))
            }
        }
    }

    func retryJob(entryID: UUID, request: DeferredAssetRequest, model: StudioModel) {
        startJob(entryID: entryID, request: request, model: model)
    }

    func cancelJob(_ requestID: UUID) {
        jobTasks[requestID]?.cancel()
        jobTasks[requestID] = nil
        updateJob(requestID, state: .failed("Canceled"))
    }

    func cancel() {
        planTask?.cancel()
        planTask = nil
        busy = false
        for (_, task) in jobTasks { task.cancel() }
        jobTasks.removeAll()
    }

    func clearConversation() {
        cancel()
        entries.removeAll()
        history.removeAll()
    }

    // MARK: Internals

    private func makeClient(model: StudioModel) -> DiscDesignAgentClient {
        let account = model.account
        let subscriptions = model.subscriptions
        let preferGateway = model.depth.preferGateway
        return DiscDesignAgentClient(
            chatGPT: account.client,
            isChatGPTConnected: { await account.session.connected },
            subscriptions: subscriptions.manager,
            isSubscriptionConnected: { provider in
                await MainActor.run { subscriptions.isConnected(provider) }
            },
            geminiAPIKey: {
                try await Task.detached(priority: .userInitiated) {
                    try GeminiCredentialStore.shared.key()
                }.value
            },
            gatewayAPIKey: {
                await Task.detached(priority: .userInitiated) {
                    AIGatewayCredentialStore.shared.optionalKey()
                }.value
            },
            preferGateway: preferGateway,
            meshy: MeshyClient(apiKey: {
                try await Task.detached(priority: .userInitiated) {
                    try MeshyCredentialStore.shared.key()
                }.value
            })
        )
    }

    private func appendHistory(user: String, assistant: String) {
        history.append(DiscDesignMessage(role: .user, content: user))
        history.append(DiscDesignMessage(role: .assistant, content: assistant))
        if history.count > 12 { history.removeFirst(history.count - 12) }
    }

    private func startJob(entryID: UUID, request: DeferredAssetRequest, model: StudioModel) {
        jobTasks[request.id]?.cancel()
        let client = makeClient(model: model)
        updateJob(request.id, state: .running(initialStage(for: request)))

        jobTasks[request.id] = Task {
            defer { jobTasks[request.id] = nil }
            do {
                switch request {
                case .depth3D(let depthRequest):
                    let content = try await client.generateDepth3D(depthRequest)
                    try Task.checkCancellation()
                    model.fulfillDeferredAsset(request, content: content)
                case .meshy3D(let meshyRequest):
                    let (loaded, _) = try await client.generateMeshy3D(meshyRequest) { progress in
                        await MainActor.run {
                            self.updateJob(request.id, state: .running("Sculpting \(progress)%"))
                        }
                    }
                    try Task.checkCancellation()
                    model.fulfillDeferredAsset(request, content: loaded)
                case .prismLayers(let prismRequest):
                    let layers = try await client.generatePrismLayers(prismRequest)
                    try Task.checkCancellation()
                    model.fulfillPrismLayers(prismRequest, layers: layers)
                }
                updateJob(request.id, state: .done)
            } catch is CancellationError {
                updateJob(request.id, state: .failed("Canceled"))
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                updateJob(request.id, state: .failed(message))
            }
        }
    }

    private func initialStage(for request: DeferredAssetRequest) -> String {
        switch request {
        case .depth3D: "Generating depth relief…"
        case .meshy3D: "Starting Meshy 3D…"
        case .prismLayers: "Decomposing 3 prism layers…"
        }
    }

    private func updateJob(_ requestID: UUID, state: DeferredJob.State) {
        for eIndex in entries.indices {
            if let jIndex = entries[eIndex].jobs.firstIndex(where: { $0.id == requestID }) {
                entries[eIndex].jobs[jIndex].state = state
                return
            }
        }
    }
}

// MARK: - AI Disc Designer Panel

struct DesignAgentView: View {
    @Bindable var model: StudioModel
    @FocusState private var composerFocused: Bool
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let agent = model.designAgent
        let configured = agent.isConfigured(account: model.account, subscriptions: model.subscriptions)
        VStack(spacing: 0) {
            headerBar(agent: agent, configured: configured)
            Divider()
            transcriptArea(agent: agent, configured: configured)
            Divider()
            composerArea(agent: agent, configured: configured)
        }
        .onAppear {
            agent.checkCredentials(meshy: model.meshy, subscriptions: model.subscriptions)
            model.depth.checkGatewayCredential()
            Task { await model.account.refresh() }
            if model.inspectorTab == .agent { composerFocused = true }
        }
        .onChange(of: model.focusAgentInputToken) { _, _ in
            composerFocused = true
        }
    }

    // MARK: Header

    private func headerBar(agent: DesignAgentStudio, configured: Bool) -> some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(DiscDesignBackend.uiCases) { backend in
                    Button {
                        agent.preferredBackend = backend
                    } label: {
                        if agent.preferredBackend == backend || (backend == .codex && agent.preferredBackend == .chatGPT) {
                            Label(backend.label, systemImage: "checkmark")
                        } else {
                            Text(backend.label)
                        }
                    }
                }
            } label: {
                StatusPill(
                    text: agent.activeBackendLabel(account: model.account, subscriptions: model.subscriptions),
                    symbol: configured ? "sparkles" : "key",
                    tone: configured ? .accent : .warn
                )
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose AI backend (Auto, Antigravity, Codex, Claude, or Gemini)")

            Spacer()

            Button {
                agent.attachVisualAnalysis.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: agent.attachVisualAnalysis ? "eye.fill" : "eye.slash")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Vision")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(agent.attachVisualAnalysis ? Theme.accent : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(
                    agent.attachVisualAnalysis ? Theme.accent.opacity(0.16) : Theme.surfaceSubtle,
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help(agent.attachVisualAnalysis
                  ? "Visual Analysis On · Sends live optical & depth sheets to the Designer"
                  : "Visual Analysis Off · Sends JSON layer state only")

            Button { openSettings() } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Connections & API Keys (⌘,)")
            .accessibilityLabel("Connections & API Keys")

            Button {
                agent.clearConversation()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(agent.entries.isEmpty ? Theme.textFaint : .secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(agent.entries.isEmpty && !agent.busy)
            .help("Clear conversation")
            .accessibilityLabel("Clear conversation")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Transcript & Empty State

    private func transcriptArea(agent: DesignAgentStudio, configured: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if agent.entries.isEmpty {
                        emptyState(agent: agent, configured: configured)
                    } else {
                        let latestMutatingID = agent.entries.last(where: { $0.role == .assistant && $0.didChange })?.id
                        ForEach(agent.entries) { entry in
                            entryCard(entry, isLatestMutation: entry.id == latestMutatingID, agent: agent)
                                .id(entry.id)
                        }
                        if agent.busy {
                            streamingCard(agent: agent)
                                .id("streaming")
                        }
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.automatic)
            .onChange(of: agent.entries.count) { _, _ in
                if let last = agent.entries.last {
                    withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .onChange(of: agent.busy) { _, isBusy in
                if isBusy {
                    withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("streaming", anchor: .bottom) }
                }
            }
        }
    }

    private func emptyState(agent: DesignAgentStudio, configured: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Label("AI Disc Designer", systemImage: "sparkles")
                    .font(Theme.sectionHeader)
                    .foregroundStyle(.primary)
                Text("Describe curved text, 3D sculptures, symmetry layouts, or full-disc reliefs. Every design turn applies as a single undo step.")
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !configured {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect Antigravity, Codex, Claude, or Gemini to start designing with AI.")
                        .font(Theme.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button {
                            model.showOnboardingSheet = true
                        } label: {
                            Text("Connect Agents…")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .controlSize(.small)

                        Button("Settings") { openSettings() }
                            .controlSize(.small)
                    }
                }
                .padding(12)
                .background(Theme.warn.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.warn.opacity(0.28), lineWidth: 0.75))
            }

            InspectorSection("Try a Prompt") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(DiscDesignAgentPrompt.starterActions) { action in
                        QuickActionTile(action: action) {
                            triggerQuickAction(action, agent: agent, configured: configured)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func entryCard(_ entry: DesignAgentStudio.Entry, isLatestMutation: Bool,
                           agent: DesignAgentStudio) -> some View {
        switch entry.role {
        case .user:
            HStack {
                Spacer(minLength: 28)
                Text(entry.text)
                    .font(Theme.label)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Theme.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: entry.error != nil ? "exclamationmark.triangle.fill" : "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(entry.error != nil ? Theme.warn : Theme.accent)
                    Text(entry.backendLabel ?? "AI Designer")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isLatestMutation {
                        Button {
                            model.openReviewPanel()
                        } label: {
                            Label("Review", systemImage: "checkmark.shield")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Run Multi-Agent Pre-Burn Review on this design (⇧⌘R)")

                        if model.canUndo {
                            Button {
                                model.undo()
                            } label: {
                                Label("Undo", systemImage: "arrow.uturn.backward")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)
                            .help("Undo this design step (⌘Z)")
                        }
                    }
                }

                if let error = entry.error {
                    Text(error)
                        .font(Theme.label)
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !entry.text.isEmpty {
                    Text(entry.text)
                        .font(Theme.label)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !entry.badges.isEmpty {
                    FlowLayout(spacing: 5, lineSpacing: 5) {
                        ForEach(entry.badges, id: \.self) { badge in
                            Text(badge)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Theme.surfaceElevated, in: Capsule())
                        }
                    }
                }

                if !entry.jobs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(entry.jobs) { job in
                            deferredJobRow(entryID: entry.id, job: job, agent: agent)
                        }
                    }
                }

                if !entry.warnings.isEmpty {
                    QuietDisclosure("\(entry.warnings.count) note\(entry.warnings.count == 1 ? "" : "s")") {
                        ForEach(Array(entry.warnings.enumerated()), id: \.offset) { _, warning in
                            Text("• \(warning)")
                                .font(Theme.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioGroupSurface(cornerRadius: 12)
        }
    }

    private func deferredJobRow(entryID: UUID, job: DesignAgentStudio.DeferredJob,
                                agent: DesignAgentStudio) -> some View {
        HStack(spacing: 8) {
            Image(systemName: job.symbol)
                .font(.system(size: 11))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(job.kindLabel) · \(job.request.name)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                switch job.state {
                case .queued:
                    Text("Queued…").font(Theme.caption).foregroundStyle(.secondary)
                case .running(let stage):
                    Text(stage).font(Theme.caption).foregroundStyle(Theme.accent)
                case .done:
                    Text("Placed on disc").font(Theme.caption).foregroundStyle(Theme.ok)
                case .failed(let message):
                    Text(message).font(Theme.caption).foregroundStyle(Theme.warn).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            switch job.state {
            case .queued, .running:
                ProgressView().controlSize(.mini)
                Button { agent.cancelJob(job.id) } label: {
                    Image(systemName: "xmark.circle").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Cancel generation")
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ok)
            case .failed:
                Button("Retry") {
                    agent.retryJob(entryID: entryID, request: job.request, model: model)
                }
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func streamingCard(agent: DesignAgentStudio) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = agent.busyStartedAt.map { max(0, Int(context.date.timeIntervalSince($0))) } ?? 0
            let statusText: String = if agent.streamedCharacters > 0 {
                "Designing… \(agent.streamedCharacters) chars · \(elapsed)s"
            } else if elapsed > 0 {
                "\(agent.busyStage) · \(elapsed)s"
            } else {
                agent.busyStage
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(statusText)
                    .font(Theme.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Stop") { agent.cancel() }
                    .controlSize(.mini)
            }
            .padding(10)
            .studioGroupSurface(cornerRadius: 10)
        }
    }

    // MARK: Composer

    private func composerArea(agent: DesignAgentStudio, configured: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !agent.entries.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(DiscDesignAgentPrompt.followUpActions) { action in
                            ChipButton(title: action.title, symbol: action.symbol) {
                                triggerQuickAction(action, agent: agent, configured: configured)
                            }
                            .disabled(agent.busy)
                        }
                    }
                }
                .scrollIndicators(.never)
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField("Describe a disc design or edit…", text: Bindable(agent).prompt, axis: .vertical)
                    .font(.system(size: 12))
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .focused($composerFocused)
                    .onSubmit {
                        guard !agent.busy, configured else { return }
                        agent.send(model: model)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(composerFocused ? Theme.accent.opacity(0.65) : Theme.hairline, lineWidth: 0.75)
                    )
                    .accessibilityLabel("AI Disc Designer prompt")

                if agent.busy {
                    Button { agent.cancel() } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                            .background(Theme.surfaceElevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Stop generating")
                    .accessibilityLabel("Stop generating")
                } else {
                    let empty = agent.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button {
                        agent.send(model: model)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle((empty || !configured) ? Theme.textFaint : Color.black.opacity(0.92))
                            .frame(width: 28, height: 28)
                            .background((empty || !configured) ? Theme.surfaceElevated : Theme.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(empty || !configured)
                    .help(configured ? "Send prompt (Return)" : "Connect ChatGPT or Gemini in Settings (⌘,)")
                    .accessibilityLabel("Send prompt")
                }
            }

            HStack {
                Text("\(model.project.layers.count) layer\(model.project.layers.count == 1 ? "" : "s") on disc")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textFaint)
                Spacer()
                Text("⌘K · ⌘Z Undo")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textFaint)
            }
        }
        .padding(14)
    }

    private func triggerQuickAction(_ action: DiscDesignAgentPrompt.QuickAction,
                                    agent: DesignAgentStudio, configured: Bool) {
        if configured {
            agent.send(action.prompt, model: model)
        } else {
            agent.prompt = action.prompt
            composerFocused = true
        }
    }
}

// MARK: - Native Inspector Header Switch

/// Native macOS segmented switch (`Inspector` | `AI Designer`) at the top of the trailing inspector.
struct InspectorPanelSwitch: View {
    @Binding var selection: InspectorPanelTab

    var body: some View {
        Picker("Inspector Mode", selection: $selection) {
            ForEach(InspectorPanelTab.allCases) { tab in
                Text(tab.label).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct QuickActionTile: View {
    let action: DiscDesignAgentPrompt.QuickAction
    let onTap: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: action.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.accent)
                Text(action.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(hovered ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(
                hovered ? Theme.surfaceHover : Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(hovered ? Theme.hairline : Theme.hairlineSubtle, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(action.prompt)
    }
}
