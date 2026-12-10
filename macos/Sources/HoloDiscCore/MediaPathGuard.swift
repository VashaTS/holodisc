import Foundation

/// Single source of truth for blocking sensitive system/credential paths when
/// loading projects or packing user media onto an optical disc image.
///
/// Always checks both the lexical standardized path and the symlink-resolved
/// canonical path (including parent directory resolution when the leaf does not
/// exist yet) so symlinked directories such as `/tmp/x -> ~/.ssh` cannot bypass
/// validation.
enum MediaPathGuard {
    private static let forbiddenSegments: [String] = [
        "/.ssh/",
        "/.aws/",
        "/.gnupg/",
        "/.kube/",
        "/.config/gh/",
        "/library/keychains/",
        "/library/application support/holodisc/credentials.json",
        "/etc/passwd",
        "/etc/shadow",
        "/etc/sudoers",
        "/private/etc/",
    ]

    static func isSensitivePath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return forbiddenSegments.contains { lower.contains($0) }
    }

    static func isSensitiveURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let lexical = url.standardizedFileURL.path
        if isSensitivePath(lexical) { return true }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        if isSensitivePath(resolved) { return true }
        let resolvedParent = url.deletingLastPathComponent()
            .resolvingSymlinksInPath()
            .appending(path: url.lastPathComponent)
            .standardizedFileURL.path
        return isSensitivePath(resolvedParent)
    }
}
