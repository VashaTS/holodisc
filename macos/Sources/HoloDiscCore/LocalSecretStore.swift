import Darwin
import Foundation

/// Errors thrown when local `0600` credential storage cannot be written.
public struct LocalSecretStoreError: Error, LocalizedError, Equatable {
    public var message: String

    public init(_ message: String) { self.message = message }

    public var errorDescription: String? { "Couldn’t save local credentials (\(message))." }
}

/// File-backed owner-only (`0600`) credential store in `HoloDiscPaths.credentialsFile`.
///
/// Open-source ad-hoc-signed macOS builds cannot keep stable Keychain ACLs across rebuilds
/// without triggering repeated login-keychain password prompts. Storing user-provided API keys
/// and OAuth tokens in an atomic `0600` JSON file inside Application Support avoids Keychain
/// popups, requires zero third-party secret managers, and automatically isolates under
/// `HOLODISC_SUPPORT_DIR` during tests and headless verification.
public final class LocalSecretStore: Sendable {
    public static let shared = LocalSecretStore()

    private let lock = NSLock()
    private let fileURLProvider: @Sendable () -> URL

    public init(fileURL: URL? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) {
        if let fileURL {
            self.fileURLProvider = { fileURL }
        } else {
            self.fileURLProvider = { HoloDiscPaths.credentialsFile(environment: environment) }
        }
    }

    public var fileURL: URL { fileURLProvider() }

    public func read(key: String) -> String? {
        lock.withLock {
            let map = loadMapUnlocked(from: fileURLProvider())
            guard let raw = map[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return nil
            }
            return raw
        }
    }

    public func write(_ value: String, forKey key: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalSecretStoreError("value is empty") }
        try lock.withLock {
            let url = fileURLProvider()
            var map = loadMapUnlocked(from: url)
            map[key] = trimmed
            try saveMapUnlocked(map, to: url)
        }
    }

    public func delete(key: String) {
        lock.withLock {
            let url = fileURLProvider()
            var map = loadMapUnlocked(from: url)
            guard map.removeValue(forKey: key) != nil else { return }
            if map.isEmpty {
                try? FileManager.default.removeItem(at: url)
            } else {
                try? saveMapUnlocked(map, to: url)
            }
        }
    }

    public func readJSON<Value: Decodable>(_ type: Value.Type, forKey key: String) throws -> Value? {
        let encoded: String? = lock.withLock {
            loadMapUnlocked(from: fileURLProvider())[key]
        }
        guard let encoded, let data = Data(base64Encoded: encoded) else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    public func writeJSON<Value: Encodable>(_ value: Value, forKey key: String) throws {
        let data = try JSONEncoder().encode(value)
        try write(data.base64EncodedString(), forKey: key)
    }

    private func loadMapUnlocked(from url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return map
    }

    private func saveMapUnlocked(_ map: [String: String], to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = Darwin.chmod(dir.path, mode_t(0o700))
        } catch {
            throw LocalSecretStoreError(error.localizedDescription)
        }
        let data: Data
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            data = try enc.encode(map)
        } catch {
            throw LocalSecretStoreError(error.localizedDescription)
        }
        // Write to a sibling temp file with 0600 permissions (O_EXCL | O_NOFOLLOW) before atomic rename
        // so no partial, symlinked, or world-readable file ever touches disk.
        let tmp = dir.appending(path: ".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else {
            throw LocalSecretStoreError(String(cString: strerror(errno)))
        }
        var writeOK = true
        data.withUnsafeBytes { raw in
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), remaining)
                if n <= 0 {
                    writeOK = false
                    break
                }
                offset += n
                remaining -= n
            }
        }
        _ = fchmod(fd, mode_t(0o600))
        _ = close(fd)
        guard writeOK else {
            try? fm.removeItem(at: tmp)
            throw LocalSecretStoreError("write failed")
        }
        if Darwin.rename(tmp.path, url.path) != 0 {
            let err = String(cString: strerror(errno))
            try? fm.removeItem(at: tmp)
            throw LocalSecretStoreError(err)
        }
        // Exclude local API keys and OAuth tokens from Time Machine and cloud backups.
        var targetURL = url
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? targetURL.setResourceValues(resourceValues)
    }
}
