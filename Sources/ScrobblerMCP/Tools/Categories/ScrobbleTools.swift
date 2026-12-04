//
//  ScrobbleTools.swift
//  ScrobblerContext
//
//  Created by Tomas Martins on 24/05/25.
//

import Foundation
import MCP
@preconcurrency import ScrobbleKit
import Logging

/// Scrobbling and now playing tools for the Last.fm MCP Server
struct ScrobbleTools {
    private let lastFMService: LastFMService
    private let logger = Logger(label: "com.lastfm.mcp-server.scrobble")

    init(lastFMService: LastFMService) {
        self.lastFMService = lastFMService
    }

    // MARK: - Tool Definitions

    static func createTools() -> [Tool] {
        return [
            createScrobbleTool(),
            createUpdateNowPlayingTool(),
            createLoveTrackTool()
        ]
    }

    private static func createScrobbleTool() -> Tool {
        let trackItemSchema: Value = .object([
            "type": .string("object"),
            "properties": .object([
                "artist": ToolSchema.string("Name of the artist who performed the track."),
                "track": ToolSchema.string("Title of the track that was played."),
                "album": ToolSchema.string("Album title (optional but recommended)."),
                "timestamp": ToolSchema.integer("Unix timestamp in seconds when playback started. Omit to use the current time."),
                "duration": ToolSchema.integer("Track length in seconds (optional).", minimum: 1),
                "track_number": ToolSchema.integer("Track number on the album (optional).", minimum: 1)
            ]),
            "required": .array([.string("artist"), .string("track")])
        ])

        return Tool(
            .scrobble,
            schema: ToolSchema.object(
                properties: [
                    "tracks": ToolSchema.array(
                        "Tracks to scrobble, in playback order (1-50). Use a single-element array to scrobble one track.",
                        items: trackItemSchema,
                        maxItems: 50
                    )
                ],
                required: ["tracks"]
            )
        )
    }

    private static func createUpdateNowPlayingTool() -> Tool {
        return Tool(
            .updateNowPlaying,
            schema: ToolSchema.object(
                properties: [
                    "artist": ToolSchema.string("Name of the artist currently playing."),
                    "track": ToolSchema.string("Title of the track currently playing."),
                    "album": ToolSchema.string("Album title (optional)."),
                    "duration": ToolSchema.integer("Track length in seconds (optional).", minimum: 1),
                    "track_number": ToolSchema.integer("Track number on the album (optional).", minimum: 1)
                ],
                required: ["artist", "track"]
            )
        )
    }

    private static func createLoveTrackTool() -> Tool {
        return Tool(
            .loveTrack,
            schema: ToolSchema.object(
                properties: [
                    "artist": ToolSchema.string("Name of the artist who performed the track."),
                    "track": ToolSchema.string("Title of the track."),
                    "loved": ToolSchema.boolean("true marks the track as loved (default); false removes it from loved tracks.", defaultValue: true)
                ],
                required: ["artist", "track"]
            )
        )
    }

    // MARK: - Tool Execution

    func execute(toolName: ToolName, arguments: [String: (any Sendable)]) async throws -> ToolResult {
        logger.info("Executing scrobble tool: \(toolName.rawValue)")

        switch toolName {
        case .scrobble:
            return try await executeScrobble(arguments: arguments)
        case .updateNowPlaying:
            return try await executeUpdateNowPlaying(arguments: arguments)
        case .loveTrack:
            return try await executeLoveTrack(arguments: arguments)
        default:
            throw ToolError.lastFMError("Invalid scrobble tool: \(toolName.rawValue)")
        }
    }

    // MARK: - Individual Tool Implementations

    private func executeScrobble(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let trackDicts = try Self.parseTracksArray(arguments)

        var tracksToScrobble: [SBKTrackToScrobble] = []
        for (index, trackData) in trackDicts.enumerated() {
            guard let artist = (trackData["artist"] as? String) ?? trackData["artist"].map({ "\($0)" }), !artist.isEmpty else {
                throw ToolError.invalidParameterType("tracks[\(index)].artist", expected: "non-empty string")
            }
            guard let track = (trackData["track"] as? String) ?? trackData["track"].map({ "\($0)" }), !track.isEmpty else {
                throw ToolError.invalidParameterType("tracks[\(index)].track", expected: "non-empty string")
            }

            // Timestamp: Unix seconds; omit = now.
            var timestamp = Date()
            if let timestampValue = Self.intValue(trackData["timestamp"]) {
                timestamp = Date(timeIntervalSince1970: TimeInterval(timestampValue))
            }

            let trackToScrobble = SBKTrackToScrobble(
                artist: artist,
                track: track,
                timestamp: timestamp,
                album: trackData["album"] as? String,
                trackNumber: Self.intValue(trackData["track_number"]),
                duration: Self.intValue(trackData["duration"])
            )
            tracksToScrobble.append(trackToScrobble)
        }

        do {
            let response = try await lastFMService.scrobbleMultipleTracks(tracksToScrobble)

            logger.info("Scrobbled \(tracksToScrobble.count) track(s): \(response.acceptedCount) accepted")

            let result = ResponseFormatters.formatMultipleScrobbleResult(response)
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to scrobble \(tracksToScrobble.count) track(s): \(error)")
            return ToolResult.failure(error: "Scrobble failed: \(error.localizedDescription)")
        }
    }

    private func executeUpdateNowPlaying(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        guard let artist = arguments.getString(for: "artist"), !artist.isEmpty else {
            throw ToolError.missingParameter("artist")
        }
        guard let track = arguments.getString(for: "track"), !track.isEmpty else {
            throw ToolError.missingParameter("track")
        }

        let album = arguments.getString(for: "album")
        let trackNumber = arguments.getInt(for: "track_number")
        let duration = arguments.getInt(for: "duration")

        do {
            let success = try await lastFMService.updateNowPlaying(
                artist: artist,
                track: track,
                album: album,
                trackNumber: trackNumber,
                duration: duration
            )

            logger.info("Successfully updated now playing: '\(track)' by '\(artist)'")

            let result = ResponseFormatters.formatNowPlayingResult(
                success: success,
                artist: artist,
                track: track,
                album: album
            )
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to update now playing for '\(track)' by '\(artist)': \(error)")
            return ToolResult.failure(error: "Update now playing failed: \(error.localizedDescription)")
        }
    }

    private func executeLoveTrack(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        guard let artist = arguments.getString(for: "artist"), !artist.isEmpty else {
            throw ToolError.missingParameter("artist")
        }
        guard let track = arguments.getString(for: "track"), !track.isEmpty else {
            throw ToolError.missingParameter("track")
        }

        let loved = arguments.getBool(for: "loved") ?? true

        do {
            if loved {
                try await lastFMService.loveTrack(track: track, artist: artist)
            } else {
                try await lastFMService.unloveTrack(track: track, artist: artist)
            }

            logger.info("Successfully \(loved ? "loved" : "unloved") track: '\(track)' by '\(artist)'")

            let result = ResponseFormatters.formatLoveResult(
                loved: loved,
                artist: artist,
                track: track
            )
            return ToolResult.success(data: result)

        } catch {
            logger.error("Failed to \(loved ? "love" : "unlove") track '\(track)' by '\(artist)': \(error)")
            return ToolResult.failure(error: "\(loved ? "Love" : "Unlove") track failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Input Parsing Helpers

    /// Parse the `tracks` argument into an array of dictionaries, accepting the
    /// various concrete collection types MCP argument decoding can produce.
    static func parseTracksArray(_ arguments: [String: (any Sendable)]) throws -> [[String: (any Sendable)]] {
        guard let tracksValue = arguments["tracks"] else {
            throw ToolError.missingParameter("tracks (array of {artist, track, album?, timestamp?, duration?, track_number?} objects)")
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
            throw ToolError.invalidParameterType("tracks", expected: "at most 50 tracks per call")
        }

        return tracks
    }

    /// Flexible integer extraction for values arriving as Int, Double, or numeric String.
    private static func intValue(_ value: (any Sendable)?) -> Int? {
        guard let value else { return nil }
        if let intValue = value as? Int { return intValue }
        if let doubleValue = value as? Double, doubleValue.truncatingRemainder(dividingBy: 1) == 0 {
            return Int(doubleValue)
        }
        if let stringValue = value as? String { return Int(stringValue) }
        return Int("\(value)")
    }
}
