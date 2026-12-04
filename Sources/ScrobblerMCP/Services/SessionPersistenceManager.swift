//
//  SessionPersistenceManager.swift
//  scrobbler-mcp
//
//  Created by Tomas Martins on 25/05/25.
//

import Foundation
#if canImport(Security)
import Security
#endif
import Logging

/// The persisted Last.fm session.
struct StoredSession: Codable, Sendable, Equatable {
    let sessionKey: String
    let username: String
}

/// A place a session can be saved. Implementations must never log the session key.
protocol SessionStore: Sendable {
    var name: String { get }
    func load() async throws -> StoredSession?
    func save(_ session: StoredSession) async throws
    func delete() async throws
}

/// Persists the Last.fm session in the platform's secure store.
///
/// - macOS: one Keychain item holding the whole session, so a launch reads the Keychain once
///   (and an untrusted build triggers at most one access prompt).
/// - Linux: the Secret Service (GNOME Keyring / KWallet) via `secret-tool` when a desktop session
///   provides it, otherwise an owner-only file in `$XDG_CONFIG_HOME/scrobbler-mcp/`.
///
/// The loaded session is cached for the life of the process.
actor SessionPersistenceManager {
    private let logger = Logger(label: "com.lastfm.mcp-server.session")
    private let primary: any SessionStore
    private let fallback: (any SessionStore)?
    private let legacy: [any SessionStore]

    private var cache: StoredSession?
    private var cacheLoaded = false

    init(primary: any SessionStore, fallback: (any SessionStore)? = nil, legacy: [any SessionStore] = []) {
        self.primary = primary
        self.fallback = fallback
        self.legacy = legacy
    }

    init() {
        #if canImport(Security)
        self.init(primary: KeychainSessionStore(), legacy: [LegacyKeychainSessionStore()])
        #else
        self.init(
            primary: SecretToolSessionStore(),
            fallback: FileSessionStore(directory: FileSessionStore.defaultDirectory()),
            legacy: [LegacyFileSessionStore()]
        )
        #endif
    }

    // MARK: - Public Interface

    func saveSession(sessionKey: String, username: String) async throws {
        let session = StoredSession(sessionKey: sessionKey, username: username)
        let store = try await persist(session)
        cache = session
        cacheLoaded = true
        logger.info("✅ Session saved to \(store) for user: \(username)")
    }

    func loadSession() async throws -> (sessionKey: String, username: String)? {
        guard let session = try await loadCached() else {
            logger.info("🔍 No saved session found")
            return nil
        }
        logger.info("📥 Loaded saved session for user: \(session.username)")
        return (session.sessionKey, session.username)
    }

    func clearSession() async throws {
        var firstError: Error?
        for store in [primary] + (fallback.map { [$0] } ?? []) + legacy {
            do {
                try await store.delete()
            } catch {
                logger.warning("Could not clear session from \(store.name): \(error.localizedDescription)")
                firstError = firstError ?? error
            }
        }
        cache = nil
        cacheLoaded = true
        if let firstError { throw firstError }
        logger.info("🗑️ Session data cleared")
    }

    func hasSession() async -> Bool {
        (try? await loadCached()) != nil
    }

    // MARK: - Internals

    private func loadCached() async throws -> StoredSession? {
        if cacheLoaded { return cache }
        cache = try await loadFromStores()
        cacheLoaded = true
        return cache
    }

    private func loadFromStores() async throws -> StoredSession? {
        if let session = try await loadIgnoringUnavailable(primary) { return session }
        if let fallback, let session = try await fallback.load() { return session }

        for store in legacy {
            guard let session = try? await store.load() else { continue }
            logger.info("Migrating saved session from \(store.name)")
            do {
                _ = try await persist(session)
                try? await store.delete()
            } catch {
                logger.warning("Could not migrate session from \(store.name): \(error.localizedDescription)")
            }
            return session
        }
        return nil
    }

    private func loadIgnoringUnavailable(_ store: any SessionStore) async throws -> StoredSession? {
        do {
            return try await store.load()
        } catch SessionPersistenceError.storeUnavailable {
            return nil
        }
    }

    /// Saves to the primary store, or to the fallback when the primary isn't usable. Returns the store's name.
    private func persist(_ session: StoredSession) async throws -> String {
        do {
            try await primary.save(session)
            if let fallback { try? await fallback.delete() }
            return primary.name
        } catch {
            guard let fallback else { throw error }
            logger.info("\(primary.name) unavailable (\(error.localizedDescription)); using \(fallback.name)")
            try await fallback.save(session)
            return fallback.name
        }
    }
}

// MARK: - macOS Keychain

#if canImport(Security)
/// One generic-password item containing the JSON-encoded session.
struct KeychainSessionStore: SessionStore {
    let name = "Keychain"
    let service = "com.lastfm.mcp-server"
    let account = "lastfm-session"

    func load() async throws -> StoredSession? {
        guard let data = try Keychain.read(service: service, account: account) else { return nil }
        guard let session = try? JSONDecoder().decode(StoredSession.self, from: data) else {
            throw SessionPersistenceError.invalidData
        }
        return session
    }

    func save(_ session: StoredSession) async throws {
        try Keychain.write(try JSONEncoder().encode(session), service: service, account: account)
    }

    func delete() async throws {
        try Keychain.delete(service: service, account: account)
    }
}

/// The 2.0-beta layout: session key and username as two separate items. Read once to migrate.
struct LegacyKeychainSessionStore: SessionStore {
    let name = "legacy Keychain items"
    let service = "com.lastfm.mcp-server"

    func load() async throws -> StoredSession? {
        guard let key = try Keychain.read(service: service, account: "lastfm-session-key"),
              let user = try Keychain.read(service: service, account: "lastfm-username"),
              let sessionKey = String(data: key, encoding: .utf8),
              let username = String(data: user, encoding: .utf8) else {
            return nil
        }
        return StoredSession(sessionKey: sessionKey, username: username)
    }

    func save(_ session: StoredSession) async throws {}

    func delete() async throws {
        try Keychain.delete(service: service, account: "lastfm-session-key")
        try Keychain.delete(service: service, account: "lastfm-username")
    }
}

enum Keychain {
    static func read(service: String, account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw SessionPersistenceError.keychainError("Failed to read session (status \(status))")
        }
        return data
    }

    static func write(_ data: Data, service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        addQuery[kSecAttrLabel as String] = "scrobbler-mcp Last.fm session"
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw SessionPersistenceError.keychainError("Failed to save session (status \(addStatus))")
        }
    }

    static func delete(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SessionPersistenceError.keychainError("Failed to delete session (status \(status))")
        }
    }
}
#endif

// MARK: - Linux Secret Service

/// Stores the session in the freedesktop Secret Service through the `secret-tool` CLI (libsecret),
/// so no native library is linked. Throws `storeUnavailable` when the tool or a D-Bus session is
/// missing (headless servers, SSH, containers), which makes the manager fall back to a file.
struct SecretToolSessionStore: SessionStore {
    let name = "Secret Service"
    let attributes = ["service", "scrobbler-mcp", "account", "lastfm-session"]
    var executable = "/usr/bin/secret-tool"
    var timeout: TimeInterval = 10

    func load() async throws -> StoredSession? {
        let result = try await run(["lookup"] + attributes)
        guard result.status == 0, !result.output.isEmpty else {
            return nil
        }
        guard let session = try? JSONDecoder().decode(StoredSession.self, from: result.output) else {
            throw SessionPersistenceError.invalidData
        }
        return session
    }

    func save(_ session: StoredSession) async throws {
        let result = try await run(["store", "--label=scrobbler-mcp Last.fm session"] + attributes,
                                   input: try JSONEncoder().encode(session))
        guard result.status == 0 else {
            throw SessionPersistenceError.storeUnavailable("secret-tool store failed (exit \(result.status))")
        }
    }

    func delete() async throws {
        _ = try? await run(["clear"] + attributes)
    }

    private func run(_ arguments: [String], input: Data? = nil) async throws -> (status: Int32, output: Data) {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw SessionPersistenceError.storeUnavailable("secret-tool is not installed")
        }
        guard ProcessInfo.processInfo.environment["DBUS_SESSION_BUS_ADDRESS"] != nil
                || FileManager.default.fileExists(atPath: "/run/user/\(getuid())/bus") else {
            throw SessionPersistenceError.storeUnavailable("no D-Bus session")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        let timeout = self.timeout
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(status: Int32, output: Data), Error>) in
            process.terminationHandler = { finished in
                let output = stdout.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: (finished.terminationStatus, output))
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: SessionPersistenceError.storeUnavailable("could not run secret-tool"))
                return
            }
            if let input { try? stdin.fileHandleForWriting.write(contentsOf: input) }
            try? stdin.fileHandleForWriting.close()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
    }
}

// MARK: - File Fallback

/// Owner-only JSON file: directory 0700, file 0600, written atomically.
struct FileSessionStore: SessionStore {
    let name: String
    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("session.json") }

    init(directory: URL) {
        self.directory = directory
        self.name = "file \(directory.appendingPathComponent("session.json").path)"
    }

    static func defaultDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let xdg = environment["XDG_CONFIG_HOME"], xdg.hasPrefix("/") {
            return URL(fileURLWithPath: xdg).appendingPathComponent("scrobbler-mcp")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config")
            .appendingPathComponent("scrobbler-mcp")
    }

    func load() async throws -> StoredSession? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw SessionPersistenceError.fileError("Failed to read session file: \(error.localizedDescription)")
        }
        guard let session = try? JSONDecoder().decode(StoredSession.self, from: data) else {
            throw SessionPersistenceError.invalidData
        }
        return session
    }

    func save(_ session: StoredSession) async throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

            let temp = directory.appendingPathComponent(".session.\(UUID().uuidString).tmp")
            guard fm.createFile(atPath: temp.path, contents: try JSONEncoder().encode(session),
                                attributes: [.posixPermissions: 0o600]) else {
                throw SessionPersistenceError.fileError("Failed to write session file")
            }
            if fm.fileExists(atPath: fileURL.path) {
                _ = try fm.replaceItemAt(fileURL, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: fileURL)
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch let error as SessionPersistenceError {
            throw error
        } catch {
            throw SessionPersistenceError.fileError("Failed to save session file: \(error.localizedDescription)")
        }
    }

    func delete() async throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch {
            throw SessionPersistenceError.fileError("Failed to delete session file: \(error.localizedDescription)")
        }
    }
}

/// The 2.0-beta Linux layout: base64 files in ~/.config/lastfm-mcp-server. Read once to migrate.
struct LegacyFileSessionStore: SessionStore {
    let name = "legacy session files"
    var directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/lastfm-mcp-server")

    func load() async throws -> StoredSession? {
        func read(_ file: String) -> String? {
            guard let encoded = try? Data(contentsOf: directory.appendingPathComponent(file)),
                  let data = Data(base64Encoded: encoded) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        guard let sessionKey = read("session_key"), let username = read("username") else { return nil }
        return StoredSession(sessionKey: sessionKey, username: username)
    }

    func save(_ session: StoredSession) async throws {}

    func delete() async throws {
        let fm = FileManager.default
        for file in ["session_key", "username"] {
            try? fm.removeItem(at: directory.appendingPathComponent(file))
        }
        _ = rmdir(directory.path)
    }
}
