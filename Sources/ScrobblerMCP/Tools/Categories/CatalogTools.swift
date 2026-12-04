//
//  CatalogTools.swift
//  ScrobblerContext
//
//  Consolidated catalog tools covering artists, albums, and tracks.
//  Replaces the former ArtistTools, AlbumTools, and TrackTools categories.
//

import Foundation
import MCP
@preconcurrency import ScrobbleKit
import Logging

/// Catalog tools (artists, albums, tracks) for the Last.fm MCP Server
struct CatalogTools {
    /// The kind of catalog item a tool operates on.
    enum ItemType: String {
        case artist
        case album
        case track
    }

    private let lastFMService: LastFMService
    private let logger = Logger(label: "com.lastfm.mcp-server.catalog")

    init(lastFMService: LastFMService) {
        self.lastFMService = lastFMService
    }

    // MARK: - Shared Schema Fragments

    private static func typeProperty(_ values: [String], context: String) -> Value {
        ToolSchema.string(
            "The kind of catalog item: \(context)",
            enumValues: values
        )
    }

    private static let artistProperty = ToolSchema.string(
        "Artist name. Last.fm autocorrects common misspellings."
    )

    private static let albumProperty = ToolSchema.string(
        "Album title. Required when type='album'."
    )

    private static let trackProperty = ToolSchema.string(
        "Track title. Required when type='track'."
    )

    // MARK: - Tool Definitions

    static func createTools() -> [Tool] {
        return [
            createSearchTool(),
            createGetInfoTool(),
            createGetSimilarTool(),
            createGetCorrectionTool(),
            createGetTagsTool(),
            createAddTagsTool(),
            createRemoveTagTool(),
            createGetArtistTopTool()
        ]
    }

    private static func createSearchTool() -> Tool {
        return Tool(
            .search,
            schema: ToolSchema.object(
                properties: [
                    "type": typeProperty(["artist", "album", "track"], context: "'artist' searches artist names, 'album' searches album titles, 'track' searches track titles."),
                    "query": ToolSchema.string("Name to search for."),
                    "limit": ToolSchema.integer("Maximum number of results per page.", minimum: 1, maximum: 50, defaultValue: 10),
                    "page": ToolSchema.integer("Page number for pagination (starts at 1).", minimum: 1, defaultValue: 1)
                ],
                required: ["type", "query"]
            )
        )
    }

    private static func createGetInfoTool() -> Tool {
        return Tool(
            .getInfo,
            schema: ToolSchema.object(
                properties: [
                    "type": typeProperty(["artist", "album", "track"], context: "'artist' needs artist only, 'album' needs artist+album, 'track' needs artist+track."),
                    "artist": artistProperty,
                    "album": albumProperty,
                    "track": trackProperty,
                    "username": ToolSchema.string("Last.fm username to include user-specific data such as play counts (optional).")
                ],
                required: ["type", "artist"]
            )
        )
    }

    private static func createGetSimilarTool() -> Tool {
        return Tool(
            .getSimilar,
            schema: ToolSchema.object(
                properties: [
                    "type": typeProperty(["artist", "track"], context: "'artist' needs artist only, 'track' needs artist+track."),
                    "artist": artistProperty,
                    "track": trackProperty,
                    "limit": ToolSchema.integer("Maximum number of similar items to return.", minimum: 1, maximum: 100, defaultValue: 10)
                ],
                required: ["type", "artist"]
            )
        )
    }

    private static func createGetCorrectionTool() -> Tool {
        return Tool(
            .getCorrection,
            schema: ToolSchema.object(
                properties: [
                    "type": typeProperty(["artist", "track"], context: "'artist' needs artist only, 'track' needs artist+track."),
                    "artist": ToolSchema.string("Artist name to check for a canonical correction."),
                    "track": ToolSchema.string("Track title to check for a canonical correction. Required when type='track'.")
                ],
                required: ["type", "artist"]
            )
        )
    }

    private static func createGetTagsTool() -> Tool {
        return Tool(
            .getTags,
            schema: ToolSchema.object(
                properties: [
                    "type": typeProperty(["artist", "album", "track"], context: "'artist' needs artist only, 'album' needs artist+album, 'track' needs artist+track."),
                    "source": ToolSchema.string(
                        "'top' returns the most popular community tags; 'user' returns personal tags from the authenticated user (or from 'username' if provided).",
                        enumValues: ["top", "user"],
                        defaultValue: "top"
                    ),
                    "artist": artistProperty,
                    "album": albumProperty,
                    "track": trackProperty,
                    "username": ToolSchema.string("Last.fm username whose personal tags to fetch when source='user' (optional; defaults to the authenticated user).")
                ],
                required: ["type", "artist"]
            )
        )
    }

    private static func createAddTagsTool() -> Tool {
        return Tool(
            .addTags,
            schema: ToolSchema.object(
                properties: [
                    "type": typeProperty(["artist", "album", "track"], context: "'artist' needs artist only, 'album' needs artist+album, 'track' needs artist+track."),
                    "artist": artistProperty,
                    "album": albumProperty,
                    "track": trackProperty,
                    "tags": ToolSchema.array(
                        "Tags to add (maximum 10 per call).",
                        items: .object(["type": .string("string")]),
                        maxItems: 10
                    )
                ],
                required: ["type", "artist", "tags"]
            )
        )
    }

    private static func createRemoveTagTool() -> Tool {
        return Tool(
            .removeTag,
            schema: ToolSchema.object(
                properties: [
                    "type": typeProperty(["artist", "album", "track"], context: "'artist' needs artist only, 'album' needs artist+album, 'track' needs artist+track."),
                    "artist": artistProperty,
                    "album": albumProperty,
                    "track": trackProperty,
                    "tag": ToolSchema.string("The tag to remove.")
                ],
                required: ["type", "artist", "tag"]
            )
        )
    }

    private static func createGetArtistTopTool() -> Tool {
        return Tool(
            .getArtistTop,
            schema: ToolSchema.object(
                properties: [
                    "kind": ToolSchema.string(
                        "'albums' returns the artist's most popular albums; 'tracks' returns their most popular tracks.",
                        enumValues: ["albums", "tracks"]
                    ),
                    "artist": artistProperty,
                    "limit": ToolSchema.integer("Maximum number of results per page.", minimum: 1, maximum: 1000, defaultValue: 50),
                    "page": ToolSchema.integer("Page number for pagination (starts at 1).", minimum: 1, defaultValue: 1)
                ],
                required: ["kind", "artist"]
            )
        )
    }

    // MARK: - Tool Execution

    func execute(toolName: ToolName, arguments: [String: (any Sendable)]) async throws -> ToolResult {
        logger.info("Executing catalog tool: \(toolName.rawValue)")

        switch toolName {
        case .search:
            return try await executeSearch(arguments: arguments)
        case .getInfo:
            return try await executeGetInfo(arguments: arguments)
        case .getSimilar:
            return try await executeGetSimilar(arguments: arguments)
        case .getCorrection:
            return try await executeGetCorrection(arguments: arguments)
        case .getTags:
            return try await executeGetTags(arguments: arguments)
        case .addTags:
            return try await executeAddTags(arguments: arguments)
        case .removeTag:
            return try await executeRemoveTag(arguments: arguments)
        case .getArtistTop:
            return try await executeGetArtistTop(arguments: arguments)
        default:
            throw ToolError.lastFMError("Invalid catalog tool: \(toolName.rawValue)")
        }
    }

    // MARK: - Individual Tool Implementations

    private func executeSearch(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let type = try parseItemType(arguments, valid: [.artist, .album, .track])
        let query = try requireString(arguments, key: "query")
        let limit = try arguments.getValidatedInt(for: "limit", min: 1, max: 50, default: 10) ?? 10
        let page = try arguments.getValidatedInt(for: "page", min: 1, max: Int.max, default: 1) ?? 1

        do {
            let result: [String: (any Sendable)]
            switch type {
            case .artist:
                let artists = try await lastFMService.searchArtist(query: query, limit: limit, page: page)
                result = ResponseFormatters.format(artists)
            case .album:
                let albums = try await lastFMService.searchAlbum(query: query, limit: limit, page: page)
                result = ResponseFormatters.format(albums)
            case .track:
                let tracks = try await lastFMService.searchTrack(query: query, limit: limit, page: page)
                result = ResponseFormatters.format(tracks)
            }

            logger.info("Search (\(type.rawValue)) for '\(query)' succeeded (page: \(page))")
            return ToolResult.success(data: result)

        } catch {
            logger.error("Search (\(type.rawValue)) failed for query '\(query)': \(error)")
            return ToolResult.failure(error: "Search failed: \(error.localizedDescription)")
        }
    }

    private func executeGetInfo(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let type = try parseItemType(arguments, valid: [.artist, .album, .track])
        let artist = try requireString(arguments, key: "artist")
        let username = arguments.getString(for: "username")

        do {
            let result: [String: (any Sendable)]
            switch type {
            case .artist:
                let info = try await lastFMService.getArtistInfo(name: artist, username: username)
                result = ResponseFormatters.format(info)
            case .album:
                let album = try requireString(arguments, key: "album", context: "required when type='album'")
                let info = try await lastFMService.getAlbumInfo(album: album, artist: artist, username: username)
                result = ResponseFormatters.format(info)
            case .track:
                let track = try requireString(arguments, key: "track", context: "required when type='track'")
                let info = try await lastFMService.getTrackInfo(track: track, artist: artist, username: username)
                result = ResponseFormatters.format(info)
            }

            logger.info("Retrieved \(type.rawValue) info for artist '\(artist)'")
            return ToolResult.success(data: result)

        } catch let error as ToolError {
            throw error
        } catch {
            logger.error("Failed to get \(type.rawValue) info for '\(artist)': \(error)")
            return ToolResult.failure(error: "Failed to get \(type.rawValue) info: \(error.localizedDescription)")
        }
    }

    private func executeGetSimilar(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let type = try parseItemType(arguments, valid: [.artist, .track])
        let artist = try requireString(arguments, key: "artist")
        let limit = try arguments.getValidatedInt(for: "limit", min: 1, max: 100, default: 10) ?? 10

        do {
            let result: [String: (any Sendable)]
            switch type {
            case .artist:
                let similar = try await lastFMService.getSimilarArtists(name: artist, limit: limit)
                result = ResponseFormatters.format(similar)
            case .track:
                let track = try requireString(arguments, key: "track", context: "required when type='track'")
                let similar = try await lastFMService.getSimilarTracks(track: track, artist: artist, limit: limit)
                result = ResponseFormatters.formatSimilarTracks(similar)
            case .album:
                throw ToolError.invalidParameterType("type", expected: "one of: artist, track")
            }

            logger.info("Retrieved similar \(type.rawValue)s for '\(artist)'")
            return ToolResult.success(data: result)

        } catch let error as ToolError {
            throw error
        } catch {
            logger.error("Failed to get similar \(type.rawValue)s for '\(artist)': \(error)")
            return ToolResult.failure(error: "Failed to get similar \(type.rawValue)s: \(error.localizedDescription)")
        }
    }

    private func executeGetCorrection(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let type = try parseItemType(arguments, valid: [.artist, .track])
        let artist = try requireString(arguments, key: "artist")

        do {
            let result: [String: (any Sendable)]
            switch type {
            case .artist:
                let corrected = try await lastFMService.getCorrectedArtistName(artist: artist)
                result = ResponseFormatters.formatArtistCorrection(corrected)
            case .track:
                let track = try requireString(arguments, key: "track", context: "required when type='track'")
                let corrected = try await lastFMService.getCorrectedTrackInfo(track: track, artist: artist)
                result = ResponseFormatters.formatTrackCorrection(corrected)
            case .album:
                throw ToolError.invalidParameterType("type", expected: "one of: artist, track")
            }

            logger.info("Retrieved \(type.rawValue) correction for '\(artist)'")
            return ToolResult.success(data: result)

        } catch let error as ToolError {
            throw error
        } catch {
            logger.error("Failed to get \(type.rawValue) correction for '\(artist)': \(error)")
            return ToolResult.failure(error: "Failed to get \(type.rawValue) correction: \(error.localizedDescription)")
        }
    }

    private func executeGetTags(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let type = try parseItemType(arguments, valid: [.artist, .album, .track])
        let source = try parseEnum(arguments, key: "source", valid: ["top", "user"], default: "top")
        let artist = try requireString(arguments, key: "artist")
        let username = arguments.getString(for: "username")

        do {
            var result: [String: (any Sendable)]
            switch type {
            case .artist:
                // ScrobbleKit/LastFMService does not expose artist top tags;
                // both sources return the user's personal tags, with a note for source='top'.
                let tags = try await lastFMService.getArtistTags(name: artist, user: username)
                result = ResponseFormatters.format(tags)
                if source == "top" {
                    result["note"] = "Artist top tags are not available through this server; returning personal tags for the authenticated user instead."
                }
            case .album:
                let album = try requireString(arguments, key: "album", context: "required when type='album'")
                let tags: [SBKTag]
                if source == "top" {
                    tags = try await lastFMService.getAlbumTopTags(album: album, artist: artist)
                } else {
                    tags = try await lastFMService.getAlbumTags(album: album, artist: artist, username: username)
                }
                result = ResponseFormatters.format(tags)
            case .track:
                let track = try requireString(arguments, key: "track", context: "required when type='track'")
                let tags: [SBKTag]
                if source == "top" {
                    tags = try await lastFMService.getTrackTopTags(track: track, artist: artist)
                } else {
                    tags = try await lastFMService.getTrackTags(track: track, artist: artist, username: username)
                }
                result = ResponseFormatters.format(tags)
            }

            logger.info("Retrieved \(source) tags for \(type.rawValue) '\(artist)'")
            return ToolResult.success(data: result)

        } catch let error as ToolError {
            throw error
        } catch {
            logger.error("Failed to get tags for \(type.rawValue) '\(artist)': \(error)")
            return ToolResult.failure(error: "Failed to get tags: \(error.localizedDescription)")
        }
    }

    private func executeAddTags(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let type = try parseItemType(arguments, valid: [.artist, .album, .track])
        let artist = try requireString(arguments, key: "artist")
        let tags = try parseTags(arguments)

        do {
            let success: Bool
            var extra: [String: (any Sendable)] = [:]
            switch type {
            case .artist:
                success = try await lastFMService.addTagsToArtist(artist: artist, tags: tags)
            case .album:
                let album = try requireString(arguments, key: "album", context: "required when type='album'")
                success = try await lastFMService.addTagsToAlbum(album: album, artist: artist, tags: tags)
                extra["album"] = album
            case .track:
                let track = try requireString(arguments, key: "track", context: "required when type='track'")
                success = try await lastFMService.addTagsToTrack(track: track, artist: artist, tags: tags)
                extra["track"] = track
            }

            logger.info("Add tags to \(type.rawValue) '\(artist)': \(success ? "success" : "failed")")

            var result = ResponseFormatters.formatTagOperationResult(
                success: success,
                operation: "add_tags",
                artist: artist,
                tags: tags
            )
            result.merge(extra) { _, new in new }
            return ToolResult.success(data: result)

        } catch let error as ToolError {
            throw error
        } catch {
            logger.error("Failed to add tags to \(type.rawValue) '\(artist)': \(error)")
            return ToolResult.failure(error: "Failed to add tags: \(error.localizedDescription)")
        }
    }

    private func executeRemoveTag(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let type = try parseItemType(arguments, valid: [.artist, .album, .track])
        let artist = try requireString(arguments, key: "artist")
        let tag = try requireString(arguments, key: "tag")

        do {
            let success: Bool
            var extra: [String: (any Sendable)] = [:]
            switch type {
            case .artist:
                success = try await lastFMService.removeTagFromArtist(artist: artist, tag: tag)
            case .album:
                let album = try requireString(arguments, key: "album", context: "required when type='album'")
                success = try await lastFMService.removeTagFromAlbum(album: album, artist: artist, tag: tag)
                extra["album"] = album
            case .track:
                let track = try requireString(arguments, key: "track", context: "required when type='track'")
                success = try await lastFMService.removeTagFromTrack(track: track, artist: artist, tag: tag)
                extra["track"] = track
            }

            logger.info("Remove tag from \(type.rawValue) '\(artist)': \(success ? "success" : "failed")")

            var result = ResponseFormatters.formatTagOperationResult(
                success: success,
                operation: "remove_tag",
                artist: artist,
                tag: tag
            )
            result.merge(extra) { _, new in new }
            return ToolResult.success(data: result)

        } catch let error as ToolError {
            throw error
        } catch {
            logger.error("Failed to remove tag from \(type.rawValue) '\(artist)': \(error)")
            return ToolResult.failure(error: "Failed to remove tag: \(error.localizedDescription)")
        }
    }

    private func executeGetArtistTop(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let kind = try parseEnum(arguments, key: "kind", valid: ["albums", "tracks"])
        let artist = try requireString(arguments, key: "artist")
        let limit = try arguments.getValidatedInt(for: "limit", min: 1, max: 1000, default: 50) ?? 50
        let page = try arguments.getValidatedInt(for: "page", min: 1, max: Int.max, default: 1) ?? 1

        do {
            let result: [String: (any Sendable)]
            if kind == "albums" {
                let albums = try await lastFMService.getArtistTopAlbums(name: artist, limit: limit, page: page)
                result = ResponseFormatters.format(albums)
            } else {
                let tracks = try await lastFMService.getArtistTopTracks(name: artist, limit: limit, page: page)
                result = ResponseFormatters.format(tracks)
            }

            logger.info("Retrieved top \(kind) for artist '\(artist)' (page: \(page))")
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to get top \(kind) for artist '\(artist)': \(error)")
            return ToolResult.failure(error: "Failed to get artist top \(kind): \(error.localizedDescription)")
        }
    }

    // MARK: - Input Parsing Helpers

    private func parseItemType(_ arguments: [String: (any Sendable)], valid: [ItemType]) throws -> ItemType {
        let validValues = valid.map(\.rawValue)
        guard let rawType = arguments.getString(for: "type"), !rawType.isEmpty else {
            throw ToolError.missingParameter("type (one of: \(validValues.joined(separator: ", ")))")
        }
        guard let type = ItemType(rawValue: rawType.lowercased()), valid.contains(type) else {
            throw ToolError.invalidParameterType("type", expected: "one of: \(validValues.joined(separator: ", "))")
        }
        return type
    }

    private func parseEnum(_ arguments: [String: (any Sendable)], key: String, valid: [String], default defaultValue: String? = nil) throws -> String {
        guard let raw = arguments.getString(for: key), !raw.isEmpty else {
            if let defaultValue {
                return defaultValue
            }
            throw ToolError.missingParameter("\(key) (one of: \(valid.joined(separator: ", ")))")
        }
        let value = raw.lowercased()
        guard valid.contains(value) else {
            throw ToolError.invalidParameterType(key, expected: "one of: \(valid.joined(separator: ", "))")
        }
        return value
    }

    private func requireString(_ arguments: [String: (any Sendable)], key: String, context: String? = nil) throws -> String {
        guard let value = arguments.getString(for: key), !value.isEmpty else {
            if let context {
                throw ToolError.missingParameter("\(key) (\(context))")
            }
            throw ToolError.missingParameter(key)
        }
        return value
    }

    private func parseTags(_ arguments: [String: (any Sendable)]) throws -> [String] {
        guard let tagsValue = arguments["tags"] else {
            throw ToolError.missingParameter("tags")
        }

        var tags: [String] = []
        if let stringArray = tagsValue as? [String] {
            tags = stringArray
        } else if let anyArray = tagsValue as? [Any] {
            tags = anyArray.map { "\($0)" }
        } else {
            throw ToolError.invalidParameterType("tags", expected: "array of strings")
        }

        tags = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        guard !tags.isEmpty, !tags.contains(where: \.isEmpty) else {
            throw ToolError.invalidParameterType("tags", expected: "non-empty array of non-empty strings")
        }

        guard tags.count <= 10 else {
            throw ToolError.invalidParameterType("tags", expected: "at most 10 tags per call")
        }

        return tags
    }
}
