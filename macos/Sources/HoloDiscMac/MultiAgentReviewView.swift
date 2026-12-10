import AppKit
import HoloDiscCore
import Observation
import SwiftUI

// MARK: - Subscription Connections Controller (Antigravity, Codex, Claude)

@MainActor
@Observable
final class AgentSubscriptionsStudio {
    let manager: AgentSubscriptionManager
    private(set) var statuses: [AgentSubscriptionProvider: AgentSubscriptionStatus] = {
        var map: [AgentSubscriptionProvider: AgentSubscriptionStatus] = [:]
        for p in AgentSubscriptionProvider.allCases {
            map[p] = AgentSubscriptionStatus(provider: p, state: .checking)
        }
        return map
    }()
    var configs: [AgentSubscriptionProvider: AgentSubscriptionConfig]
    private(set) var refreshing = false
    var actionNotice: String?

    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(manager: AgentSubscriptionManager = AgentSubscriptionManager()) {
        self.manager = manager
        self.configs = manager.store.allConfigs()
    }

    func status(for provider: AgentSubscriptionProvider) -> AgentSubscriptionStatus {
        statuses[provider] ?? AgentSubscriptionStatus(provider: provider, state: .checking)
    }

    func config(for provider: AgentSubscriptionProvider) -> AgentSubscriptionConfig {
        configs[provider] ?? AgentSubscriptionConfig()
    }

    func isConnected(_ provider: AgentSubscriptionProvider) -> Bool {
        status(for: provider).isConnected
    }

    var connectedProviders: [AgentSubscriptionProvider] {
        AgentSubscriptionProvider.allCases.filter { isConnected($0) }
    }

    var enabledConnectedProviders: [AgentSubscriptionProvider] {
        AgentSubscriptionProvider.allCases.filter { isConnected($0) && config(for: $0).enabledForReview }
    }

    func setEnabledForReview(_ enabled: Bool, for provider: AgentSubscriptionProvider) {
        var cfg = config(for: provider)
        cfg.enabledForReview = enabled
        configs[provider] = cfg
        manager.store.save(cfg, for: provider)
    }

    func setModelOverride(_ model: String, for provider: AgentSubscriptionProvider) {
        var cfg = config(for: provider)
        cfg.modelOverride = model
        configs[provider] = cfg
        manager.store.save(cfg, for: provider)
    }

    func setCustomExecutablePath(_ path: String, for provider: AgentSubscriptionProvider) {
        var cfg = config(for: provider)
        cfg.customExecutablePath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        configs[provider] = cfg
        manager.store.save(cfg, for: provider)
        refresh(provider)
    }

    func refreshAll() {
        refreshTask?.cancel()
        refreshing = true
        for p in AgentSubscriptionProvider.allCases {
            if case .checking = status(for: p).state { continue }
        }
        let mgr = manager
        refreshTask = Task {
            let results = await mgr.checkAllStatuses()
            guard !Task.isCancelled else { return }
            for (provider, st) in results {
                statuses[provider] = st
            }
            refreshing = false
        }
    }

    func refresh(_ provider: AgentSubscriptionProvider) {
        statuses[provider] = AgentSubscriptionStatus(provider: provider, state: .checking,
                                                     executablePath: statuses[provider]?.executablePath)
        let mgr = manager
        Task {
            let st = await mgr.checkStatus(for: provider)
            statuses[provider] = st
        }
    }

    /// Launches Terminal cleanly via an executable `.command` helper script (no Apple Events prompt)
    /// so the user can complete OAuth sign-in for Antigravity, Codex, or Claude in one click.
    func launchSignIn(for provider: AgentSubscriptionProvider) {
        actionNotice = nil
        let pathPrefix = manager.searchDirectories.joined(separator: ":")
        let script = """
        #!/bin/zsh
        export PATH="\(pathPrefix):$PATH"
        clear
        echo "HoloDisc — Connect \(provider.displayName) (\(provider.subscriptionLabel))"
        echo "Running: \(provider.loginCommand)"
        echo ""
        \(provider.loginCommand)
        echo ""
        echo "Done. Return to HoloDisc Settings and click Refresh."
        """
        let url = FileManager.default.temporaryDirectory
            .appending(path: "holodisc-connect-\(provider.rawValue).command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            NSWorkspace.shared.open(url)
            actionNotice = "Opened Terminal for \(provider.displayName) sign-in. Click Refresh once authenticated."
        } catch {
            actionNotice = "Run `\(provider.loginCommand)` in Terminal, then click Refresh."
        }
    }

    func openInstallPage(for provider: AgentSubscriptionProvider) {
        NSWorkspace.shared.open(provider.installURL)
    }
}

// MARK: - Multi-Agent Review Controller

@MainActor
@Observable
final class MultiAgentReviewStudio {
    enum AgentRunState: Equatable {
        case idle
        case running
        case completed(AgentReviewVerdict)
        case failed(String)
    }

    var selectedReviewers: Set<ReviewAgentKind> = []
    var focusNote = ""
    private(set) var isRenderingPack = false
    private(set) var isRunning = false
    private(set) var reviewPack: HologramReviewPack?
    private(set) var opticalPreviewImage: NSImage?
    private(set) var anaglyphPreviewImage: NSImage?
    private(set) var agentStates: [ReviewAgentKind: AgentRunState] = [:]
    private(set) var consensus: CouncilConsensus?
    private(set) var lastRunProjectTitle: String?
    var error: String?

    @ObservationIgnored private var reviewTask: Task<Void, Never>?
    @ObservationIgnored private var didAutoSelect = false

    var orderedSelectedReviewers: [ReviewAgentKind] {
        ReviewAgentKind.uiOrdered.filter { selectedReviewers.contains($0) }
    }

    var completedVerdicts: [AgentReviewVerdict] {
        ReviewAgentKind.allOrdered.compactMap { kind in
            if case .completed(let verdict) = agentStates[kind] { return verdict }
            return nil
        }
    }

    func isAvailable(_ kind: ReviewAgentKind, model: StudioModel) -> Bool {
        switch kind {
        case .subscription(.codex):
            model.subscriptions.isConnected(.codex) || model.account.connected
        case .subscription(let p):
            model.subscriptions.isConnected(p)
        case .chatGPT:
            model.account.connected
        case .gemini:
            model.designAgent.geminiSource != .missing
        }
    }

    func availableReviewers(model: StudioModel) -> [ReviewAgentKind] {
        ReviewAgentKind.uiOrdered.filter { isAvailable($0, model: model) }
    }

    func syncSelectionWithAvailable(model: StudioModel) {
        let available = Set(availableReviewers(model: model))
        // Drop any reviewer that is no longer available.
        selectedReviewers = selectedReviewers.intersection(available)
        guard !didAutoSelect || selectedReviewers.isEmpty else { return }
        var picks = Set<ReviewAgentKind>()
        for p in model.subscriptions.enabledConnectedProviders {
            picks.insert(.subscription(p))
        }
        if model.account.connected && model.subscriptions.config(for: .codex).enabledForReview {
            picks.insert(.subscription(.codex))
        }
        if picks.isEmpty {
            if available.contains(.gemini) { picks.insert(.gemini) }
        }
        if !picks.isEmpty {
            selectedReviewers = picks
            didAutoSelect = true
        }
    }

    func toggleReviewer(_ kind: ReviewAgentKind, model: StudioModel) {
        guard isAvailable(kind, model: model) else { return }
        didAutoSelect = true
        if selectedReviewers.contains(kind) {
            selectedReviewers.remove(kind)
        } else {
            selectedReviewers.insert(kind)
        }
    }

    func runReview(model: StudioModel) {
        cancel()
        error = nil
        syncSelectionWithAvailable(model: model)
        let reviewers = orderedSelectedReviewers
        guard !reviewers.isEmpty else {
            error = "Connect Antigravity, Codex, Claude, or Gemini to run a review."
            return
        }

        let projectSnapshot = model.project
        let fieldSnapshot = model.field
        let focus = focusNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let priorDir = reviewPack?.directoryURL
        let subscriptions = model.subscriptions.manager
        let chatGPT = model.account.connected ? model.account.client : nil
        let geminiKey: (@Sendable () async throws -> String)? = model.designAgent.geminiSource != .missing
            ? { @Sendable () async throws -> String in
                try await Task.detached { try GeminiCredentialStore.shared.key() }.value
            }
            : nil

        isRenderingPack = true
        isRunning = true
        consensus = nil
        lastRunProjectTitle = projectSnapshot.title
        agentStates = [:]
        for r in reviewers { agentStates[r] = .running }

        reviewTask = Task {
            defer {
                isRenderingPack = false
                isRunning = false
                reviewTask = nil
            }
            do {
                // Recompute full-resolution field if the canvas currently only holds a draft.
                let pack = try await Task.detached(priority: .userInitiated) { () throws -> HologramReviewPack in
                    if let priorDir { try? FileManager.default.removeItem(at: priorDir) }
                    let highResField: HologramField
                    if fieldSnapshot.radialBins >= 160 && fieldSnapshot.angularBins >= 768 {
                        highResField = fieldSnapshot
                    } else {
                        highResField = MultiviewProjector.project(
                            projectSnapshot,
                            options: MultiviewProjector.Options(radialBins: 200, angularBins: 960, rasterSize: 512)
                        )
                    }
                    return try HologramReviewRenderer.renderReviewPack(
                        project: projectSnapshot,
                        field: highResField,
                        panelSize: 420
                    )
                }.value
                try Task.checkCancellation()

                reviewPack = pack
                opticalPreviewImage = NSImage(data: pack.opticalMultiAnglePNG)
                anaglyphPreviewImage = NSImage(data: pack.anaglyphDepthPNG)
                isRenderingPack = false

                let engine = MultiAgentReviewer(
                    subscriptions: subscriptions,
                    chatGPT: chatGPT,
                    geminiAPIKey: geminiKey
                )

                _ = await engine.review(pack: pack, reviewers: reviewers, focusNote: focus) { kind, result in
                    await MainActor.run {
                        switch result {
                        case .success(let verdict):
                            self.agentStates[kind] = .completed(verdict)
                        case .failure(let err):
                            let msg = (err as? LocalizedError)?.errorDescription ?? err.localizedDescription
                            self.agentStates[kind] = .failed(msg)
                        }
                        let verdicts = self.completedVerdicts
                        self.consensus = verdicts.isEmpty ? nil : CouncilConsensus.synthesize(from: verdicts)
                    }
                }
            } catch is CancellationError {
                for r in reviewers where agentStates[r] == .running {
                    agentStates[r] = .failed("Canceled")
                }
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                for r in reviewers where agentStates[r] == .running {
                    agentStates[r] = .idle
                }
            }
        }
    }

    func cancel() {
        reviewTask?.cancel()
        reviewTask = nil
        isRenderingPack = false
        isRunning = false
    }

    func clearResults() {
        cancel()
        if let dir = reviewPack?.directoryURL {
            try? FileManager.default.removeItem(at: dir)
        }
        reviewPack = nil
        opticalPreviewImage = nil
        anaglyphPreviewImage = nil
        agentStates.removeAll()
        consensus = nil
        error = nil
    }

    func applyFixesInDesigner(model: StudioModel) {
        guard let prompt = consensus?.suggestedFixPrompt, !prompt.isEmpty else { return }
        model.inspectorTab = .agent
        if model.designAgent.isConfigured(account: model.account, subscriptions: model.subscriptions) {
            model.designAgent.send(prompt, model: model)
        } else {
            model.designAgent.prompt = prompt
            model.focusAgentInputToken &+= 1
        }
    }
}

// MARK: - Multi-Agent Review Panel View

struct MultiAgentReviewView: View {
    @Bindable var model: StudioModel
    @Environment(\.openSettings) private var openSettings
    @State private var expandedPreview: PreviewZoomItem?

    private struct PreviewZoomItem: Identifiable {
        let id = UUID()
        let title: String
        let image: NSImage
    }

    var body: some View {
        let review = model.review
        let subs = model.subscriptions
        let available = review.availableReviewers(model: model)

        VStack(spacing: 0) {
            headerBar(review: review, subs: subs, availableCount: available.count)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    reviewerPickerSection(review: review, subs: subs, available: available)
                    runActionSection(review: review, available: available)

                    if let error = review.error {
                        NativeBanner(text: error, symbol: "exclamationmark.triangle.fill", tone: .warn)
                    }

                    if let consensus = review.consensus {
                        consensusCard(consensus, review: review)
                    }

                    if let pack = review.reviewPack {
                        reviewPackSection(pack: pack, review: review)
                    }

                    if !review.agentStates.isEmpty {
                        verdictCardsSection(review: review)
                    } else if available.isEmpty {
                        emptyConnectCard
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.automatic)
        }
        .sheet(item: $expandedPreview) { item in
            VStack(spacing: 0) {
                HStack {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    Button("Done") { expandedPreview = nil }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                Divider()
                Image(nsImage: item.image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(14)
                    .background(Color.black)
            }
            .frame(minWidth: 720, minHeight: 520)
            .preferredColorScheme(.dark)
        }
        .onAppear {
            subs.refreshAll()
            model.designAgent.checkCredentials(meshy: model.meshy, subscriptions: subs)
            Task {
                await model.account.refresh()
                review.syncSelectionWithAvailable(model: model)
            }
        }
        .onChange(of: subs.statuses) { _, _ in
            review.syncSelectionWithAvailable(model: model)
        }
    }

    // MARK: Header

    private func headerBar(review: MultiAgentReviewStudio, subs: AgentSubscriptionsStudio, availableCount: Int) -> some View {
        HStack(spacing: 6) {
            StatusPill(
                text: availableCount == 0
                    ? "Connect Agents"
                    : "\(availableCount) Agent\(availableCount == 1 ? "" : "s") Ready",
                symbol: availableCount == 0 ? "person.2.slash" : "checkmark.shield",
                tone: availableCount == 0 ? .warn : .ok
            )

            Spacer()

            Button {
                subs.refreshAll()
                Task { await model.account.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(subs.refreshing)
            .help("Refresh Antigravity, Codex, and Claude subscription status")
            .accessibilityLabel("Refresh Agent Subscriptions")

            Button { openSettings() } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Manage Subscriptions & Connections (⌘,)")
            .accessibilityLabel("Manage Subscriptions & Connections")

            Button { review.clearResults() } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(review.reviewPack == nil && review.agentStates.isEmpty ? Theme.textFaint : .secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(review.reviewPack == nil && review.agentStates.isEmpty && !review.isRunning)
            .help("Clear review results")
            .accessibilityLabel("Clear review results")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Reviewer Picker

    private func reviewerPickerSection(review: MultiAgentReviewStudio, subs: AgentSubscriptionsStudio,
                                       available: [ReviewAgentKind]) -> some View {
        InspectorSection("Review Council") {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(ReviewAgentKind.uiOrdered) { kind in
                    let ready = review.isAvailable(kind, model: model)
                    let selected = review.selectedReviewers.contains(kind)
                    Button {
                        if ready {
                            review.toggleReviewer(kind, model: model)
                        } else {
                            model.showOnboardingSheet = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(ready ? (selected ? Theme.ok : Theme.accent.opacity(0.65)) : Theme.textFaint)
                                .frame(width: 6, height: 6)
                            Text(kind.displayName)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        }
                        .foregroundStyle(ready ? (selected ? .primary : .secondary) : Theme.textFaint)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            selected ? Theme.accent.opacity(0.20) : Theme.surfaceSubtle,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                selected ? Theme.accent.opacity(0.65) : Theme.hairlineSubtle,
                                lineWidth: 0.75
                            )
                        )
                    }
                    .buttonStyle(.plain)
                    .help(reviewerHelpText(kind: kind, ready: ready, subs: subs))
                }
            }
            Text("Renders multi-angle diffraction, stereo anaglyph, and Z-depth sheets and sends them to each selected agent in parallel.")
                .font(Theme.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reviewerHelpText(kind: ReviewAgentKind, ready: Bool, subs: AgentSubscriptionsStudio) -> String {
        switch kind {
        case .subscription(.codex):
            if ready {
                let badge = subs.isConnected(.codex) ? subs.status(for: .codex).badgeText : "Connected"
                return "Codex (\(badge)) — click to include or exclude"
            }
            return "Codex: not signed in. Click to connect."
        case .subscription(let p):
            let st = subs.status(for: p)
            return ready ? "\(p.displayName) (\(st.badgeText)) — click to include or exclude" : "\(p.displayName): \(st.badgeText). Click to connect."
        case .chatGPT:
            return ready ? "ChatGPT (Connected) — click to include or exclude" : "Sign in with ChatGPT in Settings (⌘,)"
        case .gemini:
            return ready ? "Gemini API (Configured) — click to include or exclude" : "Add a Gemini API key in Settings (⌘,)"
        }
    }

    // MARK: Run Action

    private func runActionSection(review: MultiAgentReviewStudio, available: [ReviewAgentKind]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Review focus (optional, e.g. check face & hub gap)", text: Bindable(review).focusNote)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .disabled(review.isRunning)

            HStack(spacing: 8) {
                if review.isRunning {
                    Button {
                        review.cancel()
                    } label: {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(review.isRenderingPack ? "Rendering Optical Sheets…" : "Stop Review")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .controlSize(.regular)
                } else {
                    let count = review.selectedReviewers.count
                    Button {
                        review.runReview(model: model)
                    } label: {
                        Label(
                            count > 1 ? "Run \(count)-Agent Review" : "Run Hologram Review",
                            systemImage: "checkmark.shield"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .controlSize(.regular)
                    .disabled(count == 0 || model.project.layers.isEmpty)
                    .help(count == 0 ? "Select at least one connected agent above" : "Render optical sheets and run pre-burn review (⇧⌘R)")
                }
            }
        }
    }

    // MARK: Consensus Card

    private func consensusCard(_ consensus: CouncilConsensus, review: MultiAgentReviewStudio) -> some View {
        let toneColor: Color = switch consensus.decision {
        case .go: Theme.ok
        case .conditional: Theme.warn
        case .noGo: Color.red
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(consensus.decision.label)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.9))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(toneColor, in: Capsule())

                Text(String(format: "%.1f / 10", consensus.averageScore))
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.primary)

                Spacer()

                Text(consensus.agreementText)
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
            }

            if !consensus.mergedBlockers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Blockers before burn")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.warn)
                    ForEach(Array(consensus.mergedBlockers.prefix(5).enumerated()), id: \.offset) { _, b in
                        Text("• \(b)")
                            .font(Theme.caption)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if consensus.suggestedFixPrompt != nil {
                Button {
                    review.applyFixesInDesigner(model: model)
                } label: {
                    Label("Apply Fixes in AI Designer", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("Send the council's blocker fixes to AI Disc Designer as one undoable edit")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(toneColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(toneColor.opacity(0.35), lineWidth: 0.75)
        )
    }

    // MARK: Rendered Optical & Depth Pack

    private func reviewPackSection(pack: HologramReviewPack, review: MultiAgentReviewStudio) -> some View {
        InspectorSection("Optical Inspection Sheets") {
            HStack(spacing: 8) {
                if let img = review.opticalPreviewImage {
                    previewThumb(title: "Multi-Angle Optical", image: img)
                }
                if let img = review.anaglyphPreviewImage {
                    previewThumb(title: "Anaglyph + Depth", image: img)
                }
            }
            let m = pack.metrics
            HStack(spacing: 8) {
                Text(String(format: "Dark %.0f%%", m.darkSpacePercent))
                Text("·")
                Text(String(format: "Z %+.1f..%+.1f mm", m.zMinMm, m.zMaxMm))
                Text("·")
                Text(String(format: "Ø %.0f mm", m.activeOuterRadiusMm * 2))
            }
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(.secondary)
            if m.hubClearanceWarning || m.rimClearanceWarning {
                Text(m.hubClearanceWarning && m.rimClearanceWarning
                     ? "Geometry touches both hub and outer rim margins."
                     : m.hubClearanceWarning
                        ? "Geometry approaches the 24 mm inner hub margin."
                        : "Geometry approaches the 58 mm outer rim margin.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.warn)
            }
        }
    }

    private func previewThumb(title: String, image: NSImage) -> some View {
        Button {
            expandedPreview = PreviewZoomItem(title: title, image: image)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 82)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(6)
            .studioGroupSurface(cornerRadius: 9)
        }
        .buttonStyle(.plain)
        .help("Click to inspect full-resolution \(title)")
    }

    // MARK: Per-Agent Cards

    private func verdictCardsSection(review: MultiAgentReviewStudio) -> some View {
        InspectorSection("Agent Verdicts") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ReviewAgentKind.allOrdered) { kind in
                    if let state = review.agentStates[kind] {
                        agentCard(kind: kind, state: state)
                    }
                }
            }
        }
    }

    private func agentCard(kind: ReviewAgentKind, state: MultiAgentReviewStudio.AgentRunState) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(kind.displayName)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                switch state {
                case .idle:
                    Text("Idle").font(Theme.caption).foregroundStyle(Theme.textFaint)
                case .running:
                    ProgressView().controlSize(.mini)
                    Text("Inspecting…").font(Theme.caption).foregroundStyle(.secondary)
                case .completed(let v):
                    let tone: StatusPill.Tone = switch v.decision {
                    case .go: .ok
                    case .conditional: .warn
                    case .noGo: .warn
                    }
                    StatusPill(
                        text: String(format: "%@ · %.1f/10", v.decision.label, v.score),
                        symbol: v.decision == .go ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                        tone: tone
                    )
                case .failed:
                    StatusPill(text: "Error", symbol: "xmark.circle.fill", tone: .warn)
                }
            }

            switch state {
            case .completed(let v):
                if !v.summary.isEmpty {
                    Text(v.summary)
                        .font(Theme.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !v.blockers.isEmpty {
                    ForEach(Array(v.blockers.enumerated()), id: \.offset) { _, b in
                        Text("• Blocker: \(b)")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !v.strengths.isEmpty || !v.improvements.isEmpty {
                    QuietDisclosure("Details (\(String(format: "%.1fs", v.elapsedSeconds)))") {
                        ForEach(Array(v.strengths.enumerated()), id: \.offset) { _, s in
                            Text("✓ \(s)")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.ok)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(Array(v.improvements.enumerated()), id: \.offset) { _, imp in
                            Text("→ \(imp)")
                                .font(Theme.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            case .failed(let msg):
                Text(msg)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            case .idle, .running:
                EmptyView()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGroupSurface(cornerRadius: 10)
    }

    private var emptyConnectCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connect Your Agent Subscriptions")
                .font(.system(size: 12.5, weight: .semibold))
            Text("Use your existing Antigravity, Codex, or Claude subscriptions (or ChatGPT / Gemini) to inspect every hologram before burning a write-once BD-R.")
                .font(Theme.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Connections Settings…") { openSettings() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioGroupSurface(cornerRadius: 11)
    }
}
