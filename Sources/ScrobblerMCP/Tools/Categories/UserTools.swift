//
//  UserTools.swift
//  ScrobblerContext
//
//  Created by Tomas Martins on 24/05/25.
//

import Foundation
import MCP
@preconcurrency import ScrobbleKit
import Logging

/// User-related tools for the Last.fm MCP Server
struct UserTools {
    /// The kind of top item a user listing can return.
    enum TopItemType: String {
        case artists
        case albums
        case tracks
        case tags
    }

    static let validPeriods = ["7day", "1month", "3month", "6month", "12month", "overall"]

    private let lastFMService: LastFMService
    private let logger = Logger(label: "com.lastfm.mcp-server.user")

    init(lastFMService: LastFMService) {
        self.lastFMService = lastFMService
    }

    // MARK: - Shared Schema Fragments

    private static let userProperty = ToolSchema.string("Last.fm username.")

    private static func limitProperty(max: Int, defaultValue: Int) -> Value {
        ToolSchema.integer("Maximum number of results per page.", minimum: 1, maximum: max, defaultValue: defaultValue)
    }

    private static let pageProperty = ToolSchema.integer("Page number for pagination (starts at 1).", minimum: 1, defaultValue: 1)

    // MARK: - Tool Definitions

    static func createTools() -> [Tool] {
        return [
            createGetUserInfoTool(),
            createGetUserRecentTracksTool(),
            createGetUserTopTool(),
            createGetUserLovedTracksTool(),
            createGetUserFriendsTool(),
            createGetUserPersonalTagsTool()
        ]
    }

    private static func createGetUserInfoTool() -> Tool {
        return Tool(
            .getUserInfo,
            schema: ToolSchema.object(
                properties: ["user": userProperty],
                required: ["user"]
            )
        )
    }

    private static func createGetUserRecentTracksTool() -> Tool {
        return Tool(
            .getUserRecentTracks,
            schema: ToolSchema.object(
                properties: [
                    "user": userProperty,
                    "limit": limitProperty(max: 200, defaultValue: 50),
                    "page": pageProperty
                ],
                required: ["user"]
            )
        )
    }

    private static func createGetUserTopTool() -> Tool {
        return Tool(
            .getUserTop,
            schema: ToolSchema.object(
                properties: [
                    "type": ToolSchema.string(
                        "What to rank: 'artists', 'albums', or 'tracks' by play count, or 'tags' by how often the user applied them.",
                        enumValues: ["artists", "albums", "tracks", "tags"]
                    ),
                    "user": userProperty,
                    "period": ToolSchema.string(
                        "Time window for the ranking: '7day' (last week), '1month', '3month', '6month', '12month', or 'overall' (entire account history). Not applicable when type='tags'.",
                        enumValues: validPeriods,
                        defaultValue: "overall"
                    ),
                    "limit": limitProperty(max: 1000, defaultValue: 10),
                    "page": pageProperty
                ],
                required: ["type", "user"]
            )
        )
    }

    private static func createGetUserLovedTracksTool() -> Tool {
        return Tool(
            .getUserLovedTracks,
            schema: ToolSchema.object(
                properties: [
                    "user": userProperty,
                    "limit": limitProperty(max: 50, defaultValue: 50),
                    "page": pageProperty
                ],
                required: ["user"]
            )
        )
    }

    private static func createGetUserFriendsTool() -> Tool {
        return Tool(
            .getUserFriends,
            schema: ToolSchema.object(
                properties: [
                    "user": userProperty,
                    "limit": limitProperty(max: 50, defaultValue: 50),
                    "page": pageProperty
                ],
                required: ["user"]
            )
        )
    }

    private static func createGetUserPersonalTagsTool() -> Tool {
        return Tool(
            .getUserPersonalTags,
            schema: ToolSchema.object(
                properties: [
                    "user": userProperty,
                    "tag": ToolSchema.string("The personal tag to look up."),
                    "limit": limitProperty(max: 50, defaultValue: 50),
                    "page": pageProperty
                ],
                required: ["user", "tag"]
            )
        )
    }

    // MARK: - Tool Execution

    func execute(toolName: ToolName, arguments: [String: (any Sendable)]) async throws -> ToolResult {
        logger.info("Executing user tool: \(toolName.rawValue)")

        switch toolName {
        case .getUserInfo:
            return try await executeGetUserInfo(arguments: arguments)
        case .getUserRecentTracks:
            return try await executeGetUserRecentTracks(arguments: arguments)
        case .getUserTop:
            return try await executeGetUserTop(arguments: arguments)
        case .getUserLovedTracks:
            return try await executeGetUserLovedTracks(arguments: arguments)
        case .getUserFriends:
            return try await executeGetUserFriends(arguments: arguments)
        case .getUserPersonalTags:
            return try await executeGetUserPersonalTags(arguments: arguments)
        default:
            throw ToolError.lastFMError("Invalid user tool: \(toolName.rawValue)")
        }
    }

    // MARK: - Individual Tool Implementations

    private func executeGetUserInfo(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let user = try requireUser(arguments)

        do {
            let userInfo = try await lastFMService.getUserInfo(username: user)

            logger.info("Retrieved user info for: \(user)")

            let result = ResponseFormatters.formatUserInfo(userInfo)
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to get user info for '\(user)': \(error)")
            return ToolResult.failure(error: "Failed to get user info: \(error.localizedDescription)")
        }
    }

    private func executeGetUserRecentTracks(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let user = try requireUser(arguments)
        let limit = try arguments.getValidatedInt(for: "limit", min: 1, max: 200, default: 50) ?? 50
        let page = try arguments.getValidatedInt(for: "page", min: 1, max: Int.max, default: 1) ?? 1

        do {
            let recentTracks = try await lastFMService.getUserRecentTracks(
                user: user,
                limit: limit,
                page: page
            )

            logger.info("Retrieved \(recentTracks.results.count) recent tracks for user: \(user)")

            let result = ResponseFormatters.format(recentTracks)
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to get recent tracks for user '\(user)': \(error)")
            return ToolResult.failure(error: "Failed to get recent tracks: \(error.localizedDescription)")
        }
    }

    private func executeGetUserTop(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        guard let rawType = arguments.getString(for: "type"), !rawType.isEmpty else {
            throw ToolError.missingParameter("type (one of: artists, albums, tracks, tags)")
        }
        guard let type = TopItemType(rawValue: rawType.lowercased()) else {
            throw ToolError.invalidParameterType("type", expected: "one of: artists, albums, tracks, tags")
        }

        let user = try requireUser(arguments)
        let period = try validatePeriod(arguments.getString(for: "period") ?? "overall")
        let limit = try arguments.getValidatedInt(for: "limit", min: 1, max: 1000, default: 10) ?? 10
        let page = try arguments.getValidatedInt(for: "page", min: 1, max: Int.max, default: 1) ?? 1

        do {
            let result: [String: (any Sendable)]
            switch type {
            case .artists:
                let topArtists = try await lastFMService.getUserTopArtists(user: user, period: period, limit: limit, page: page)
                result = ResponseFormatters.format(topArtists)
            case .albums:
                let topAlbums = try await lastFMService.getUserTopAlbums(user: user, period: period, limit: limit, page: page)
                result = ResponseFormatters.format(topAlbums)
            case .tracks:
                let topTracks = try await lastFMService.getUserTopTracks(user: user, period: period, limit: limit, page: page)
                result = ResponseFormatters.format(topTracks)
            case .tags:
                // Period does not apply to user top tags.
                let topTags = try await lastFMService.getUserTopTags(user: user, limit: limit)
                result = ResponseFormatters.format(topTags)
            }

            logger.info("Retrieved top \(type.rawValue) for user: \(user) (period: \(period))")
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to get top \(type.rawValue) for user '\(user)': \(error)")
            return ToolResult.failure(error: "Failed to get top \(type.rawValue): \(error.localizedDescription)")
        }
    }

    private func executeGetUserLovedTracks(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let user = try requireUser(arguments)
        let limit = try arguments.getValidatedInt(for: "limit", min: 1, max: 50, default: 50) ?? 50
        let page = try arguments.getValidatedInt(for: "page", min: 1, max: Int.max, default: 1) ?? 1

        do {
            let lovedTracks = try await lastFMService.getUserLovedTracks(user: user, limit: limit, page: page)

            logger.info("Retrieved \(lovedTracks.tracks.count) loved tracks for user: \(user)")

            let result = ResponseFormatters.format(lovedTracks)
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to get loved tracks for user '\(user)': \(error)")
            return ToolResult.failure(error: "Failed to get loved tracks: \(error.localizedDescription)")
        }
    }

    private func executeGetUserFriends(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let user = try requireUser(arguments)
        let limit = try arguments.getValidatedInt(for: "limit", min: 1, max: 50, default: 50) ?? 50
        let page = try arguments.getValidatedInt(for: "page", min: 1, max: Int.max, default: 1) ?? 1

        do {
            let friends = try await lastFMService.getUserFriends(user: user, limit: limit, page: page)

            logger.info("Retrieved \(friends.count) friends for user: \(user)")

            let result = ResponseFormatters.format(friends)
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to get friends for user '\(user)': \(error)")
            return ToolResult.failure(error: "Failed to get user friends: \(error.localizedDescription)")
        }
    }

    private func executeGetUserPersonalTags(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let user = try requireUser(arguments)
        guard let tag = arguments.getString(for: "tag"), !tag.isEmpty else {
            throw ToolError.missingParameter("tag")
        }
        let limit = try arguments.getValidatedInt(for: "limit", min: 1, max: 50, default: 50) ?? 50
        let page = try arguments.getValidatedInt(for: "page", min: 1, max: Int.max, default: 1) ?? 1

        do {
            let taggedArtists = try await lastFMService.getUserPersonalTagsForArtists(
                user: user,
                tag: tag,
                limit: limit,
                page: page
            )

            logger.info("Retrieved \(taggedArtists.results.count) artists tagged '\(tag)' by user: \(user)")

            let result = ResponseFormatters.format(taggedArtists)
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to get personal tagged artists for user '\(user)': \(error)")
            return ToolResult.failure(error: "Failed to get personal tagged artists: \(error.localizedDescription)")
        }
    }

    // MARK: - Input Parsing Helpers

    private func requireUser(_ arguments: [String: (any Sendable)]) throws -> String {
        guard let user = arguments.getString(for: "user"), !user.isEmpty else {
            throw ToolError.missingParameter("user")
        }
        return user
    }

    private func validatePeriod(_ period: String) throws -> String {
        let normalized = period.lowercased()
        guard Self.validPeriods.contains(normalized) else {
            throw ToolError.invalidParameterType("period", expected: "one of: \(Self.validPeriods.joined(separator: ", "))")
        }
        return normalized
    }
}
