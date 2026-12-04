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
            // Auth
            "authenticate", "auth_status", "logout",
            // Catalog
            "search", "get_info", "get_similar", "get_correction",
            "get_tags", "add_tags", "remove_tag", "get_artist_top",
            // User
            "get_user_info", "get_user_recent_tracks", "get_user_top",
            "get_user_loved_tracks", "get_user_friends", "get_user_personal_tags",
            // Scrobble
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

        // Same arguments with track present pass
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
            // Source builds ship without credentials.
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
