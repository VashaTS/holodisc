import AppKit
import SwiftUI

/// Handles ChatGPT-style zero-drag, one-click installation into `/Applications`
/// when `HoloDisc.app` is launched from a DMG, Downloads, Desktop, or Gatekeeper
/// App Translocation path.
@MainActor
@Observable
final class AppInstallCoordinator {
    static let shared = AppInstallCoordinator()

    var showInstallSheet = false
    private(set) var isInstalling = false
    private(set) var installStatus: String?
    private(set) var errorMessage: String?

    private static let dismissedPathKey = "HoloDisc.dismissedInstallPath.v1"

    private init() {}

    /// True when the running app bundle is outside `/Applications` and `~/Applications`
    /// and is a real user-facing `.app` (not a local dev build or QA harness).
    var isOutsideApplications: Bool {
        Self.needsInstallPrompt(
            bundleURL: Bundle.main.bundleURL,
            environment: ProcessInfo.processInfo.environment
        )
    }

    nonisolated static func needsInstallPrompt(
        bundleURL: URL,
        environment: [String: String]
    ) -> Bool {
        guard bundleURL.pathExtension == "app" else { return false }
        if environment["HOLODISC_SNAPSHOT_QA"] == "1" || environment["HOLODISC_SUPPORT_DIR"] != nil {
            return false
        }
        let path = bundleURL.standardizedFileURL.path
        // Already installed in system or user Applications.
        if path.hasPrefix("/Applications/") { return false }
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Applications", directoryHint: .isDirectory).standardizedFileURL.path
        if path.hasPrefix(userApps + "/") { return false }

        // Skip local developer builds & CI worktrees.
        let devMarkers = ["/DerivedData/", "/.build/", "/dist/HoloDisc.app", "/_worktrees/", "/.t3/worktrees/"]
        if devMarkers.contains(where: { path.contains($0) }) { return false }

        return true
    }

    /// Evaluates once after launch whether to offer the one-click Install modal.
    func checkOnLaunch() {
        guard isOutsideApplications else { return }
        let currentPath = Bundle.main.bundleURL.standardizedFileURL.path
        if UserDefaults.standard.string(forKey: Self.dismissedPathKey) == currentPath {
            return
        }
        showInstallSheet = true
    }

    func keepHere() {
        let currentPath = Bundle.main.bundleURL.standardizedFileURL.path
        UserDefaults.standard.set(currentPath, forKey: Self.dismissedPathKey)
        showInstallSheet = false
    }

    /// Copies the running `.app` atomically into `/Applications/HoloDisc.app`,
    /// relaunches the installed copy, and cleans up the DMG mount or Downloads copy.
    func installAndOpen() {
        guard !isInstalling else { return }
        isInstalling = true
        errorMessage = nil
        installStatus = "Installing to Applications…"

        let sourceURL = Bundle.main.bundleURL.standardizedFileURL
        let destinationURL = URL(fileURLWithPath: "/Applications/HoloDisc.app")

        Task {
            do {
                let installedURL = try await Task.detached(priority: .userInitiated) {
                    try Self.performCopy(from: sourceURL, to: destinationURL)
                }.value

                installStatus = "Opening HoloDisc…"

                // If launched from Downloads/Desktop (writable, non-DMG), move source to Trash to avoid duplicates.
                let sourcePath = sourceURL.path
                let isFromDMG = sourcePath.hasPrefix("/Volumes/")
                let isTranslocated = sourcePath.contains("/AppTranslocation/")
                if !isFromDMG && !isTranslocated {
                    try? FileManager.default.trashItem(at: sourceURL, resultingItemURL: nil)
                }

                // Launch the installed copy cleanly.
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                config.activates = true
                _ = try await NSWorkspace.shared.openApplication(at: installedURL, configuration: config)

                // If launched from a mounted HoloDisc DMG, detach the disk image in the background.
                if isFromDMG, let volumeRoot = Self.dmgVolumeRoot(for: sourceURL) {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/bin/sh")
                    proc.arguments = Self.dmgDetachArguments(for: volumeRoot.path)
                    try? proc.run()
                }

                // Terminate the temporary instance now that the installed app is open.
                NSApp.terminate(nil)
            } catch {
                isInstalling = false
                installStatus = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    nonisolated static func dmgDetachArguments(for volumePath: String) -> [String] {
        // Pass volumePath as positional $1 (never interpolated into the shell command string)
        // so metacharacters in crafted DMG volume names cannot inject shell commands.
        ["-c", "sleep 1.2 && /usr/bin/hdiutil detach -quiet -- \"$1\"", "_", volumePath]
    }

    private nonisolated static func dmgVolumeRoot(for url: URL) -> URL? {
        let comps = url.standardizedFileURL.pathComponents
        guard comps.count >= 3, comps[0] == "/", comps[1] == "Volumes" else { return nil }
        return URL(fileURLWithPath: "/Volumes/\(comps[2])")
    }

    private nonisolated static func performCopy(from source: URL, to preferredDestination: URL) throws -> URL {
        let fm = FileManager.default
        let appsDir = preferredDestination.deletingLastPathComponent()

        // Prefer /Applications when writable; fall back to ~/Applications if /Applications is restricted.
        let targetDir: URL
        if fm.isWritableFile(atPath: appsDir.path) {
            targetDir = appsDir
        } else {
            let userApps = fm.homeDirectoryForCurrentUser.appending(path: "Applications", directoryHint: .isDirectory)
            try fm.createDirectory(at: userApps, withIntermediateDirectories: true)
            targetDir = userApps
        }

        let finalURL = targetDir.appending(path: "HoloDisc.app")
        let stagingURL = targetDir.appending(path: ".HoloDisc-install-\(UUID().uuidString).app")

        defer {
            if fm.fileExists(atPath: stagingURL.path) {
                try? fm.removeItem(at: stagingURL)
            }
        }

        // Preserve symlinks, code signatures, and resource forks via `ditto`.
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        copy.arguments = [source.path, stagingURL.path]
        let errPipe = Pipe()
        copy.standardError = errPipe
        try copy.run()
        copy.waitUntilExit()
        guard copy.terminationStatus == 0 else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Copy failed."
            throw NSError(domain: "org.holodisc.install", code: Int(copy.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "Could not install HoloDisc: \(errText)"])
        }

        // Best-effort clear quarantine on our freshly copied destination so relaunch opens immediately.
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", stagingURL.path]
        try? xattr.run()
        xattr.waitUntilExit()

        if fm.fileExists(atPath: finalURL.path) {
            _ = try fm.replaceItemAt(finalURL, withItemAt: stagingURL, backupItemName: nil, options: [])
        } else {
            try fm.moveItem(at: stagingURL, to: finalURL)
        }
        return finalURL
    }
}

// MARK: - Minimal One-Click Install Sheet

/// Clean, ChatGPT-style single-button install prompt shown when `HoloDisc.app` is opened
/// outside `/Applications`. Zero drag-and-drop required.
struct InstallHoloDiscSheet: View {
    @Bindable var installer: AppInstallCoordinator

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.14))
                    .frame(width: 96, height: 96)
                    .blur(radius: 16)

                if let icon = AppIconManager.shared.previewImage(for: AppIconManager.shared.selected, pointSize: 76) {
                    Image(nsImage: icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .shadow(color: .black.opacity(0.26), radius: 12, y: 5)
                } else {
                    Image(systemName: "opticaldisc")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.top, 6)

            VStack(spacing: 6) {
                Text("Install HoloDisc")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("Moves HoloDisc to your Applications folder so Spotlight, updates, and .holodisc files work smoothly.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 320)
            }

            if let error = installer.errorMessage {
                NativeBanner(text: error, symbol: "exclamationmark.triangle.fill", tone: .warn)
            }

            VStack(spacing: 8) {
                Button {
                    installer.installAndOpen()
                } label: {
                    HStack(spacing: 8) {
                        if installer.isInstalling {
                            ProgressView().controlSize(.small)
                        }
                        Text(installer.installStatus ?? "Install & Open")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(installer.isInstalling)
                .keyboardShortcut(.defaultAction)

                Button("Keep Here") {
                    installer.keepHere()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .disabled(installer.isInstalling)
                .padding(.top, 2)
            }
            .frame(maxWidth: 260)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(width: 400)
        .interactiveDismissDisabled(installer.isInstalling)
    }
}
