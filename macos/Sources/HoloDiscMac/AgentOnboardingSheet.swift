import AppKit
import HoloDiscCore
import SwiftUI

// MARK: - Shared Agent Connection Row (Settings + Onboarding)

/// Unified connection row for Antigravity, Codex (consolidating Codex CLI + built-in ChatGPT OAuth),
/// and Claude. No subtitles; shows clean provider name, live status pill, model picker when connected,
/// and one-click Sign In / Install actions.
struct AgentProviderRow: View {
    @Bindable var model: StudioModel
    let provider: AgentSubscriptionProvider
    var showReviewToggle: Bool = true
    var showCustomPathDisclosure: Bool = true

    private var status: AgentSubscriptionStatus {
        model.subscriptions.status(for: provider)
    }

    private var config: AgentSubscriptionConfig {
        model.subscriptions.config(for: provider)
    }

    /// Codex unifies local Codex CLI and built-in ChatGPT OAuth into a single sign-in.
    private var isConnected: Bool {
        if provider == .codex {
            return status.isConnected || model.account.connected
        }
        return status.isConnected
    }

    private var isConnectedViaOAuthOnly: Bool {
        provider == .codex && !status.isConnected && model.account.connected
    }

    private var badgeText: String {
        if isConnectedViaOAuthOnly {
            return "Connected"
        }
        if provider == .codex, case .notInstalled = status.state {
            return model.account.busy ? "Signing in…" : "Not signed in"
        }
        return status.badgeText
    }

    private var badgeTone: StatusPill.Tone {
        if isConnected { return .ok }
        if case .checking = status.state { return .neutral }
        return .warn
    }

    private var selectedModelBinding: Binding<String> {
        Binding(
            get: { provider.normalizedModelOverride(config.modelOverride) },
            set: { model.subscriptions.setModelOverride($0, for: provider) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: provider.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isConnected ? Theme.accent : .secondary)
                        .frame(width: 18)
                    Text(provider.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    StatusPill(
                        text: badgeText,
                        symbol: isConnected ? "checkmark.circle.fill" : provider.symbol,
                        tone: badgeTone
                    )

                    if isConnectedViaOAuthOnly {
                        Button("Sign Out") {
                            model.account.signOut()
                        }
                        .controlSize(.small)
                    } else if !isConnected {
                        if provider == .codex, case .notInstalled = status.state {
                            Button(model.account.busy ? "Waiting…" : "Sign In…") {
                                model.account.signIn()
                            }
                            .controlSize(.small)
                            .disabled(model.account.busy)
                        } else if case .notInstalled = status.state {
                            Button("Install…") {
                                model.subscriptions.openInstallPage(for: provider)
                            }
                            .controlSize(.small)
                        } else {
                            Button("Sign In…") {
                                model.subscriptions.launchSignIn(for: provider)
                            }
                            .controlSize(.small)
                        }
                    }

                    Button {
                        model.subscriptions.refresh(provider)
                        if provider == .codex {
                            Task { await model.account.refresh() }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .help("Re-check \(provider.displayName) status")
                }
            }

            if provider == .codex, let error = model.account.error, !isConnected {
                Text(error)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isConnected {
                HStack(spacing: 12) {
                    Picker("Model", selection: selectedModelBinding) {
                        ForEach(provider.modelChoices, id: \.id) { choice in
                            Text(choice.label).tag(choice.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: 200)

                    Spacer()

                    if showReviewToggle {
                        Toggle("Include in Review", isOn: Binding(
                            get: { config.enabledForReview },
                            set: { model.subscriptions.setEnabledForReview($0, for: provider) }
                        ))
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                    }
                }
            } else if showCustomPathDisclosure {
                QuietDisclosure("Custom \(provider.executableName) CLI path") {
                    HStack(spacing: 6) {
                        TextField(
                            "/usr/local/bin/\(provider.executableName)",
                            text: Binding(
                                get: { config.customExecutablePath },
                                set: { model.subscriptions.setCustomExecutablePath($0, for: provider) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)

                        if provider == .codex, case .notInstalled = status.state {
                            Button("Install CLI…") {
                                model.subscriptions.openInstallPage(for: .codex)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - First-Launch Agent Onboarding Sheet

struct AgentOnboardingSheet: View {
    @Bindable var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    private var connectedCount: Int {
        AgentSubscriptionProvider.allCases.filter { provider in
            if provider == .codex {
                return model.subscriptions.isConnected(.codex) || model.account.connected
            }
            return model.subscriptions.isConnected(provider)
        }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                if let iconImage = AppIconManager.shared.image(for: AppIconManager.shared.selected) {
                    Image(nsImage: iconImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 64, height: 64)
                } else {
                    ZStack {
                        Circle()
                            .fill(Theme.accent.opacity(0.14))
                            .frame(width: 54, height: 54)
                        Image(systemName: "opticaldisc")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }

                Text("Connect Your Agents")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("Connect Antigravity, Codex, or Claude to design 3D holograms, curate mixtapes, and run multi-agent pre-burn reviews.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }
            .padding(.top, 24)
            .padding(.horizontal, 24)
            .padding(.bottom, 18)

            Divider()

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(AgentSubscriptionProvider.allCases) { provider in
                        AgentProviderRow(
                            model: model,
                            provider: provider,
                            showReviewToggle: false,
                            showCustomPathDisclosure: false
                        )
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .studioGroupSurface(cornerRadius: 10)
                    }

                    if let notice = model.subscriptions.actionNotice {
                        Text(notice)
                            .font(Theme.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }

                    HStack {
                        Button {
                            model.subscriptions.refreshAll()
                            Task { await model.account.refresh() }
                        } label: {
                            Label(model.subscriptions.refreshing ? "Checking…" : "Refresh Status", systemImage: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .controlSize(.small)
                        .disabled(model.subscriptions.refreshing)

                        Spacer()

                        Button("API Keys & Drive Settings…") {
                            model.completeAgentOnboarding()
                            dismiss()
                            openSettings()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.accent)
                    }
                    .padding(.top, 4)
                    .padding(.horizontal, 2)
                }
                .padding(20)
            }

            Divider()

            HStack {
                Button("Skip for Now") {
                    model.completeAgentOnboarding()
                    dismiss()
                }
                .controlSize(.regular)

                Spacer()

                Button {
                    model.completeAgentOnboarding()
                    dismiss()
                } label: {
                    Text(connectedCount > 0 ? "Continue (\(connectedCount) Connected)" : "Start Creating")
                        .frame(minWidth: 132)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 520, height: 470)
        .onAppear {
            model.subscriptions.refreshAll()
            Task { await model.account.refresh() }
        }
    }
}
