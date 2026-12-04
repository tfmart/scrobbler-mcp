//
//  ToolExecutor.swift
//  ScrobblerContext
//
//  Created by Tomas Martins on 17/05/25.
//

import Foundation
import MCP
import Logging

/// Handles execution of MCP tool calls with proper error handling and logging
struct ToolExecutor {
    private let toolRegistry: ToolRegistry
    private let logger = Logger(label: "com.lastfm.mcp-server.executor")

    init(toolRegistry: ToolRegistry) {
        self.toolRegistry = toolRegistry
    }

    /// Get all available tools
    func getAvailableTools() -> [Tool] {
        return toolRegistry.getAllTools()
    }

    /// Execute a tool with the given arguments
    func execute(toolName: String, arguments: [String: (any Sendable)]?) async throws -> CallTool.Result {
        let startTime = Date()
        logger.info("Executing tool: \(toolName)")

        do {
            let result = try await toolRegistry.executeTool(
                name: toolName,
                arguments: arguments ?? [:]
            )

            let executionTime = Date().timeIntervalSince(startTime)
            logger.info("Tool \(toolName) \(result.success ? "completed" : "returned an error") in \(String(format: "%.3f", executionTime))s")

            let jsonString = try result.toJSON()
            return CallTool.Result(content: [
                .text(text: jsonString, annotations: nil, _meta: nil)
            ], isError: !result.success)

        } catch {
            let executionTime = Date().timeIntervalSince(startTime)
            logger.error("Tool \(toolName) failed after \(String(format: "%.3f", executionTime))s: \(error)")

            let errorResult = ToolResult.failure(error: error.localizedDescription)
            let jsonString = try errorResult.toJSON()

            return CallTool.Result(content: [
                .text(text: jsonString, annotations: nil, _meta: nil)
            ], isError: true)
        }
    }

    // MARK: - Validation

    /// Validate tool arguments before execution
    func validateToolArguments(toolName: String, arguments: [String: (any Sendable)]) throws {
        guard let tool = ToolName(rawValue: toolName) else {
            throw ToolError.lastFMError("Unknown tool: \(toolName)")
        }

        try validateToolArguments(tool: tool, arguments: arguments)
    }

    /// Validate tool arguments using ToolName enum.
    ///
    /// This is a lightweight structural check (required parameters, enum values,
    /// numeric bounds). The category implementations perform their own
    /// type-conditional validation with detailed error messages.
    func validateToolArguments(tool: ToolName, arguments: [String: (any Sendable)]) throws {
        switch tool {
        // MARK: Authentication
        case .authenticate:
            if arguments["wait_seconds"] != nil {
                _ = try arguments.getValidatedInt(for: "wait_seconds", min: 0, max: AuthTools.maxWaitSeconds)
            }

        case .authStatus, .logout:
            break

        // MARK: Catalog
        case .search:
            try requireEnum(arguments, key: "type", values: ["artist", "album", "track"])
            try requireString(arguments, key: "query")
            try validatePagination(arguments, maxLimit: 50)

        case .getInfo:
            let type = try requireEnum(arguments, key: "type", values: ["artist", "album", "track"])
            try requireString(arguments, key: "artist")
            try requireConditional(arguments, type: type)

        case .getSimilar:
            let type = try requireEnum(arguments, key: "type", values: ["artist", "track"])
            try requireString(arguments, key: "artist")
            try requireConditional(arguments, type: type)
            if arguments["limit"] != nil {
                _ = try arguments.getValidatedInt(for: "limit", min: 1, max: 100)
            }

        case .getCorrection:
            let type = try requireEnum(arguments, key: "type", values: ["artist", "track"])
            try requireString(arguments, key: "artist")
            try requireConditional(arguments, type: type)

        case .getTags:
            let type = try requireEnum(arguments, key: "type", values: ["artist", "album", "track"])
            try requireString(arguments, key: "artist")
            try requireConditional(arguments, type: type)
            if arguments["source"] != nil {
                try requireEnum(arguments, key: "source", values: ["top", "user"])
            }

        case .addTags:
            let type = try requireEnum(arguments, key: "type", values: ["artist", "album", "track"])
            try requireString(arguments, key: "artist")
            try requireConditional(arguments, type: type)
            try validateTagsArray(arguments)

        case .removeTag:
            let type = try requireEnum(arguments, key: "type", values: ["artist", "album", "track"])
            try requireString(arguments, key: "artist")
            try requireConditional(arguments, type: type)
            try requireString(arguments, key: "tag")

        case .getArtistTop:
            try requireEnum(arguments, key: "kind", values: ["albums", "tracks"])
            try requireString(arguments, key: "artist")
            try validatePagination(arguments, maxLimit: 1000)

        // MARK: User
        case .getUserInfo:
            try requireString(arguments, key: "user")

        case .getUserRecentTracks, .getUserLovedTracks, .getUserFriends:
            try requireString(arguments, key: "user")
            try validatePagination(arguments, maxLimit: 1000)

        case .getUserTop:
            try requireEnum(arguments, key: "type", values: ["artists", "albums", "tracks", "tags"])
            try requireString(arguments, key: "user")
            try validatePagination(arguments, maxLimit: 1000)
            if arguments["period"] != nil {
                try requireEnum(arguments, key: "period", values: ["7day", "1month", "3month", "6month", "12month", "overall"])
            }

        case .getUserPersonalTags:
            try requireString(arguments, key: "user")
            try requireString(arguments, key: "tag")
            try validatePagination(arguments, maxLimit: 1000)

        // MARK: Scrobble
        case .scrobble:
            try validateScrobbleTracks(arguments)

        case .updateNowPlaying:
            try requireString(arguments, key: "artist")
            try requireString(arguments, key: "track")
            if arguments["duration"] != nil {
                _ = try arguments.getValidatedInt(for: "duration", min: 1)
            }
            if arguments["track_number"] != nil {
                _ = try arguments.getValidatedInt(for: "track_number", min: 1)
            }

        case .loveTrack:
            try requireString(arguments, key: "artist")
            try requireString(arguments, key: "track")
        }
    }

    // MARK: - Validation Helpers

    @discardableResult
    private func requireString(_ arguments: [String: (any Sendable)], key: String) throws -> String {
        guard let value = arguments.getString(for: key), !value.isEmpty else {
            throw ToolError.missingParameter(key)
        }
        return value
    }

    @discardableResult
    private func requireEnum(_ arguments: [String: (any Sendable)], key: String, values: [String]) throws -> String {
        guard let value = arguments.getString(for: key), !value.isEmpty else {
            throw ToolError.missingParameter("\(key) (one of: \(values.joined(separator: ", ")))")
        }
        guard values.contains(value.lowercased()) else {
            throw ToolError.invalidParameterType(key, expected: "one of: \(values.joined(separator: ", "))")
        }
        return value.lowercased()
    }

    /// Enforce parameters that become required for specific `type` values
    /// (type='album' requires `album`, type='track' requires `track`).
    private func requireConditional(_ arguments: [String: (any Sendable)], type: String) throws {
        switch type {
        case "album":
            guard let album = arguments.getString(for: "album"), !album.isEmpty else {
                throw ToolError.missingParameter("album (required when type='album')")
            }
        case "track":
            guard let track = arguments.getString(for: "track"), !track.isEmpty else {
                throw ToolError.missingParameter("track (required when type='track')")
            }
        default:
            break
        }
    }

    private func validatePagination(_ arguments: [String: (any Sendable)], maxLimit: Int) throws {
        if arguments["limit"] != nil {
            _ = try arguments.getValidatedInt(for: "limit", min: 1, max: maxLimit)
        }
        if arguments["page"] != nil {
            _ = try arguments.getValidatedInt(for: "page", min: 1)
        }
    }

    private func validateTagsArray(_ arguments: [String: (any Sendable)]) throws {
        guard let tagsValue = arguments["tags"] else {
            throw ToolError.missingParameter("tags")
        }

        let tags: [String]
        if let stringArray = tagsValue as? [String] {
            tags = stringArray
        } else if let anyArray = tagsValue as? [any Sendable] {
            tags = anyArray.compactMap { $0 as? String }
            guard tags.count == anyArray.count else {
                throw ToolError.invalidParameterType("tags", expected: "array of strings")
            }
        } else {
            throw ToolError.invalidParameterType("tags", expected: "non-empty array of strings")
        }

        guard !tags.isEmpty else {
            throw ToolError.invalidParameterType("tags", expected: "non-empty array of strings")
        }
        guard tags.count <= 10 else {
            throw ToolError.invalidParameterType("tags", expected: "at most 10 tags per call (Last.fm limit)")
        }
        for tag in tags where tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ToolError.invalidParameterType("tags", expected: "array of non-empty strings")
        }
    }

    private func validateScrobbleTracks(_ arguments: [String: (any Sendable)]) throws {
        guard let tracksValue = arguments["tracks"] else {
            throw ToolError.missingParameter("tracks (array of {artist, track, album?, timestamp?, duration?, track_number?})")
        }

        let tracks: [[String: (any Sendable)]] = try {
            if let array = tracksValue as? [[String: (any Sendable)]] {
                return array
            } else if let array = tracksValue as? [[String: String]] {
                return array.map { $0.mapValues { $0 as (any Sendable) } }
            } else if let array = tracksValue as? [any Sendable] {
                return try array.enumerated().map { index, item in
                    if let dict = item as? [String: (any Sendable)] {
                        return dict
                    } else if let dict = item as? [String: String] {
                        return dict.mapValues { $0 as (any Sendable) }
                    } else {
                        throw ToolError.invalidParameterType("tracks[\(index)]", expected: "track object with artist and track fields")
                    }
                }
            } else {
                throw ToolError.invalidParameterType("tracks", expected: "non-empty array of track objects")
            }
        }()

        guard !tracks.isEmpty else {
            throw ToolError.invalidParameterType("tracks", expected: "non-empty array of track objects")
        }
        guard tracks.count <= 50 else {
            throw ToolError.invalidParameterType("tracks", expected: "at most 50 tracks per call (Last.fm limit)")
        }

        for (index, track) in tracks.enumerated() {
            guard let artist = track["artist"] as? String, !artist.isEmpty else {
                throw ToolError.invalidParameterType("tracks[\(index)].artist", expected: "non-empty string")
            }

            guard let trackName = track["track"] as? String, !trackName.isEmpty else {
                throw ToolError.invalidParameterType("tracks[\(index)].track", expected: "non-empty string")
            }

            if let album = track["album"], !(album is String) {
                throw ToolError.invalidParameterType("tracks[\(index)].album", expected: "string")
            }

            if let timestamp = track["timestamp"],
               !(timestamp is String || timestamp is Int || timestamp is Double) {
                throw ToolError.invalidParameterType("tracks[\(index)].timestamp", expected: "Unix timestamp (seconds) as number or string")
            }

            if let duration = track["duration"],
               !(duration is Int || duration is Double) {
                throw ToolError.invalidParameterType("tracks[\(index)].duration", expected: "number (seconds)")
            }

            if let trackNumber = track["track_number"], !(trackNumber is Int) {
                throw ToolError.invalidParameterType("tracks[\(index)].track_number", expected: "integer")
            }
        }
    }
}
