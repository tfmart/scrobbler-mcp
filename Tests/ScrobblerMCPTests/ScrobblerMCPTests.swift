//
//  ScrobblerMCPTests.swift
//  scrobbler-mcp
//

import Foundation
import Testing
import MCP
@testable import ScrobblerMCP

// MARK: - Tool Surface

@Suite("Tool surface")
struct ToolSurfaceTests {
    @Test("Exposes exactly the 20 consolidated tools")
    func toolCount() {
        let expected: Set<String> = [
            "authenticate", "auth_status", "logout",
            "search", "get_info", "get_similar", "get_correction",
            "get_tags", "add_tags", "remove_tag", "get_artist_top",
            "get_user_info", "get_user_recent_tracks", "get_user_top",
            "get_user_loved_tracks", "get_user_friends", "get_user_personal_tags",
            "scrobble", "update_now_playing", "love_track",
        ]

        let actual = Set(ToolName.allCases.map(\.rawValue))
        #expect(actual == expected)
        #expect(ToolName.allCases.count == 20)
    }

    @Test("Every ToolName produces a registered MCP tool")
    func registeredToolsMatchEnum() {
        let tools = AuthTools.createTools()
            + CatalogTools.createTools()
            + UserTools.createTools()
            + ScrobbleTools.createTools()

        let registered = Set(tools.map(\.name))
        let declared = Set(ToolName.allCases.map(\.rawValue))
        #expect(registered == declared)
    }

    @Test("Read-only tools carry readOnlyHint")
    func readOnlyAnnotations() {
        let readOnly: [ToolName] = [
            .authStatus, .search, .getInfo, .getSimilar, .getCorrection,
            .getTags, .getArtistTop, .getUserInfo, .getUserRecentTracks,
            .getUserTop, .getUserLovedTracks, .getUserFriends, .getUserPersonalTags,
        ]

        for tool in readOnly {
            #expect(tool.annotations.readOnlyHint == true, "\(tool.rawValue) should be read-only")
        }
    }

    @Test("Write tools are not marked read-only")
    func writeAnnotations() {
        let writes: [ToolName] = [.scrobble, .updateNowPlaying, .loveTrack, .addTags, .removeTag, .logout, .authenticate]

        for tool in writes {
            #expect(tool.annotations.readOnlyHint != true, "\(tool.rawValue) must not be read-only")
        }
    }

    @Test("Additive writes are marked non-destructive")
    func additiveWritesNotDestructive() {
        for tool in [ToolName.scrobble, .updateNowPlaying, .addTags, .loveTrack] {
            #expect(tool.annotations.destructiveHint == false, "\(tool.rawValue) is additive")
        }
    }

    @Test("Auth-required tools are exactly the write operations")
    func authRequiredTools() {
        let expected: Set<ToolName> = [.scrobble, .updateNowPlaying, .loveTrack, .addTags, .removeTag]
        #expect(Set(ToolName.authenticationRequiredTools) == expected)
    }

    @Test("Every tool has a non-empty description and title")
    func descriptionsPresent() {
        for tool in ToolName.allCases {
            #expect(!tool.description.isEmpty)
            #expect(!tool.title.isEmpty)
        }
    }
}

// MARK: - Argument Validation

@Suite("Argument validation")
struct ValidationTests {
    private var executor: ToolExecutor {
        ToolExecutor(toolRegistry: ToolRegistry(lastFMService: LastFMService(apiKey: "test", secretKey: "test")))
    }

    @Test("Missing required parameter is rejected")
    func missingRequired() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(tool: .search, arguments: ["type": "artist"])
        }
    }

    @Test("Invalid enum value is rejected")
    func badEnumValue() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(tool: .search, arguments: ["type": "podcast", "query": "test"])
        }
    }

    @Test("type=track requires track parameter")
    func conditionalRequirement() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(tool: .getInfo, arguments: ["type": "track", "artist": "Queen"])
        }

        #expect(throws: Never.self) {
            try executor.validateToolArguments(
                tool: .getInfo,
                arguments: ["type": "track", "artist": "Queen", "track": "Bohemian Rhapsody"]
            )
        }
    }

    @Test("type=album requires album parameter")
    func albumConditional() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(tool: .getTags, arguments: ["type": "album", "artist": "Queen"])
        }
    }

    @Test("Valid search arguments pass")
    func validSearch() {
        #expect(throws: Never.self) {
            try executor.validateToolArguments(
                tool: .search,
                arguments: ["type": "artist", "query": "Radiohead", "limit": 5]
            )
        }
    }

    @Test("Out-of-bounds limit is rejected")
    func limitBounds() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(
                tool: .search,
                arguments: ["type": "artist", "query": "Radiohead", "limit": 9999]
            )
        }
    }

    @Test("Invalid period is rejected")
    func badPeriod() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(
                tool: .getUserTop,
                arguments: ["type": "artists", "user": "someone", "period": "2week"]
            )
        }
    }

    @Test("Empty scrobble tracks array is rejected")
    func emptyScrobble() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(tool: .scrobble, arguments: ["tracks": [[String: String]]()])
        }
    }

    @Test("Scrobble track without artist is rejected")
    func scrobbleMissingArtist() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(
                tool: .scrobble,
                arguments: ["tracks": [["track": "Bohemian Rhapsody"]]]
            )
        }
    }

    @Test("Valid scrobble batch passes")
    func validScrobble() {
        #expect(throws: Never.self) {
            try executor.validateToolArguments(
                tool: .scrobble,
                arguments: ["tracks": [["artist": "Queen", "track": "Bohemian Rhapsody"]]]
            )
        }
    }

    @Test("More than 10 tags is rejected")
    func tooManyTags() {
        let tags = (1...11).map { "tag\($0)" }
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(
                tool: .addTags,
                arguments: ["type": "artist", "artist": "Queen", "tags": tags]
            )
        }
    }

    @Test("Unknown tool name is rejected")
    func unknownTool() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(toolName: "search_artist", arguments: [:])
        }
    }
}

// MARK: - Credentials

@Suite("Configuration")
struct ConfigurationTests {
    @Test("Environment credentials override the bundled app")
    func environmentOverride() throws {
        let config = try Configuration(environment: ["LASTFM_API_KEY": "key", "LASTFM_SECRET_KEY": "secret"])
        #expect(config.apiKey == "key")
        #expect(config.secretKey == "secret")
        #expect(config.credentialSource == .environment)
    }

    @Test("Setting only one environment variable is an error")
    func incompleteEnvironment() {
        #expect(throws: ConfigurationError.self) {
            try Configuration(environment: ["LASTFM_API_KEY": "key"])
        }
        #expect(throws: ConfigurationError.self) {
            try Configuration(environment: ["LASTFM_API_KEY": "  ", "LASTFM_SECRET_KEY": "secret"])
        }
    }

    @Test("With no environment, falls back to bundled credentials or fails clearly")
    func bundledFallback() {
        if Configuration.bundledCredentials() == nil {
            #expect(throws: ConfigurationError.self) { try Configuration(environment: [:]) }
        } else {
            #expect((try? Configuration(environment: [:]))?.credentialSource == .bundled)
        }
    }
}

@Suite("Pending sign-in")
struct PendingAuthStoreTests {
    @Test("Stores, returns and clears the in-flight token")
    func lifecycle() async {
        let store = PendingAuthStore()
        #expect(await store.current() == nil)

        let url = URL(string: "https://www.last.fm/api/auth/?api_key=k&token=t")!
        let auth = await store.start(token: "t", url: url)
        #expect(auth.expiresAt > Date())
        #expect(await store.current()?.token == "t")

        await store.clear()
        #expect(await store.current() == nil)
    }
}

@Suite("Auth argument validation")
struct AuthArgumentTests {
    let executor = ToolExecutor(toolRegistry: ToolRegistry(lastFMService: LastFMService(apiKey: "k", secretKey: "s")))

    @Test("wait_seconds above the maximum is rejected")
    func waitTooLong() {
        #expect(throws: ToolError.self) {
            try executor.validateToolArguments(tool: .authenticate, arguments: ["wait_seconds": 10_000])
        }
    }
}

// MARK: - Session persistence

actor MemoryStore: SessionStore {
    nonisolated let name: String
    private var session: StoredSession?
    private let failSaves: Bool
    private(set) var loads = 0

    init(name: String = "memory", session: StoredSession? = nil, failSaves: Bool = false) {
        self.name = name
        self.session = session
        self.failSaves = failSaves
    }

    func load() async throws -> StoredSession? {
        loads += 1
        return session
    }

    func save(_ session: StoredSession) async throws {
        if failSaves { throw SessionPersistenceError.storeUnavailable("test") }
        self.session = session
    }

    func delete() async throws { session = nil }
    func current() -> StoredSession? { session }
}

@Suite("Session persistence")
struct SessionPersistenceTests {
    let session = StoredSession(sessionKey: "sk", username: "tfmart")

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("scrobbler-mcp-tests-\(UUID().uuidString)")
    }

    @Test("File store round-trips with owner-only permissions")
    func fileStorePermissions() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileSessionStore(directory: dir)

        try await store.save(session)
        #expect(try await store.load() == session)

        let fileMode = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
        let dirMode = try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int
        #expect(fileMode == 0o600)
        #expect(dirMode == 0o700)

        try await store.save(StoredSession(sessionKey: "sk2", username: "tfmart"))
        #expect(try await store.load()?.sessionKey == "sk2")

        try await store.delete()
        #expect(try await store.load() == nil)
    }

    @Test("File store honours XDG_CONFIG_HOME")
    func xdgDirectory() {
        #expect(FileSessionStore.defaultDirectory(environment: ["XDG_CONFIG_HOME": "/tmp/xdg"]).path == "/tmp/xdg/scrobbler-mcp")
        #expect(FileSessionStore.defaultDirectory(environment: ["XDG_CONFIG_HOME": "relative"]).path.hasSuffix("/.config/scrobbler-mcp"))
    }

    @Test("Falls back when the primary store can't save")
    func fallback() async throws {
        let primary = MemoryStore(failSaves: true)
        let fallback = MemoryStore(name: "fallback")
        let manager = SessionPersistenceManager(primary: primary, fallback: fallback)

        try await manager.saveSession(sessionKey: "sk", username: "tfmart")
        #expect(await fallback.current() == session)
        #expect(await primary.current() == nil)
    }

    @Test("Migrates a legacy session into the primary store once")
    func migration() async throws {
        let primary = MemoryStore()
        let legacy = MemoryStore(name: "legacy", session: session)
        let manager = SessionPersistenceManager(primary: primary, legacy: [legacy])

        #expect(try await manager.loadSession()?.username == "tfmart")
        #expect(await primary.current() == session)
        #expect(await legacy.current() == nil)
    }

    @Test("Reads the store once per process")
    func cachesLoads() async throws {
        let primary = MemoryStore(session: session)
        let manager = SessionPersistenceManager(primary: primary)

        _ = try await manager.loadSession()
        _ = await manager.hasSession()
        _ = try await manager.loadSession()
        #expect(await primary.loads == 1)

        try await manager.clearSession()
        #expect(await manager.hasSession() == false)
    }

    @Test("secret-tool store reports unavailable when the tool is missing")
    func secretToolMissing() async {
        let store = SecretToolSessionStore(executable: "/nonexistent/secret-tool")
        await #expect(throws: SessionPersistenceError.self) {
            try await store.save(StoredSession(sessionKey: "sk", username: "u"))
        }
    }
}
