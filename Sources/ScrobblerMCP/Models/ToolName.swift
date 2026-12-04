//
//  ToolName.swift
//  ScrobblerContext
//
//  Created by Tomas Martins on 24/05/25.
//

import Foundation
import MCP

/// Enum representing all available tool names in the Last.fm MCP Server.
///
/// The server exposes exactly 20 consolidated tools across 4 categories:
/// Authentication (3), Catalog (8), User (6), and Scrobble (3).
enum ToolName: String, CaseIterable {
    // MARK: - Authentication Tools

    case authenticate = "authenticate"
    case authStatus = "auth_status"
    case logout = "logout"

    // MARK: - Catalog Tools (artists, albums, tracks)

    case search = "search"
    case getInfo = "get_info"
    case getSimilar = "get_similar"
    case getCorrection = "get_correction"
    case getTags = "get_tags"
    case addTags = "add_tags"
    case removeTag = "remove_tag"
    case getArtistTop = "get_artist_top"

    // MARK: - User Tools

    case getUserInfo = "get_user_info"
    case getUserRecentTracks = "get_user_recent_tracks"
    case getUserTop = "get_user_top"
    case getUserLovedTracks = "get_user_loved_tracks"
    case getUserFriends = "get_user_friends"
    case getUserPersonalTags = "get_user_personal_tags"

    // MARK: - Scrobble Tools

    case scrobble = "scrobble"
    case updateNowPlaying = "update_now_playing"
    case loveTrack = "love_track"

    // MARK: - Computed Properties

    /// The category this tool belongs to
    var category: ToolCategory {
        switch self {
        case .authenticate, .authStatus, .logout:
            return .authentication
        case .search, .getInfo, .getSimilar, .getCorrection, .getTags, .addTags, .removeTag, .getArtistTop:
            return .catalog
        case .getUserInfo, .getUserRecentTracks, .getUserTop, .getUserLovedTracks, .getUserFriends, .getUserPersonalTags:
            return .user
        case .scrobble, .updateNowPlaying, .loveTrack:
            return .scrobble
        }
    }

    /// Whether this tool requires authentication
    var requiresAuthentication: Bool {
        switch self {
        case .scrobble, .updateNowPlaying, .loveTrack, .addTags, .removeTag:
            return true
        default:
            return false
        }
    }

    /// Human-friendly display title for the tool
    var title: String {
        switch self {
        case .authenticate: return "Authenticate with Last.fm"
        case .authStatus: return "Authentication Status"
        case .logout: return "Log Out"
        case .search: return "Search Catalog"
        case .getInfo: return "Get Item Info"
        case .getSimilar: return "Get Similar Items"
        case .getCorrection: return "Get Name Correction"
        case .getTags: return "Get Tags"
        case .addTags: return "Add Tags"
        case .removeTag: return "Remove Tag"
        case .getArtistTop: return "Get Artist Top Albums or Tracks"
        case .getUserInfo: return "Get User Profile"
        case .getUserRecentTracks: return "Get User Recent Tracks"
        case .getUserTop: return "Get User Top Items"
        case .getUserLovedTracks: return "Get User Loved Tracks"
        case .getUserFriends: return "Get User Friends"
        case .getUserPersonalTags: return "Get User Personal Tags"
        case .scrobble: return "Scrobble Tracks"
        case .updateNowPlaying: return "Update Now Playing"
        case .loveTrack: return "Love or Unlove Track"
        }
    }

    /// Human-readable description of the tool, written as self-contained onboarding documentation.
    var description: String {
        switch self {
        case .authenticate:
            return "Sign in with Last.fm in the browser: opens the Last.fm authorization page and waits up to wait_seconds for the user to approve access. If it returns status 'authorization_pending', ask the user to approve in the browser, then call auth_status to finish. The session is saved, so this is only needed once. If you already have a valid Last.fm session key, pass it as session_key to skip the browser. Required before using scrobble, update_now_playing, love_track, add_tags, or remove_tag."
        case .authStatus:
            return "Report the current Last.fm authentication state, including the authenticated username. If not currently authenticated, automatically restores a previously saved session, or completes a pending browser sign-in started by authenticate; otherwise use the authenticate tool."
        case .logout:
            return "Clear the active Last.fm session and any saved session data. Idempotent; after logout, tools that require authentication will fail until authenticate is called again."
        case .search:
            return "Search the Last.fm catalog by name and return paginated matches. type selects what to search: 'artist' matches artist names, 'album' matches album titles, 'track' matches track titles. No authentication required."
        case .getInfo:
            return "Get detailed Last.fm metadata for a single item. type='artist' requires only artist; type='album' requires artist and album; type='track' requires artist and track. Last.fm autocorrects misspelled names; pass username to include that user's play counts."
        case .getSimilar:
            return "List items similar to a given one, ranked by Last.fm's similarity score. type='artist' requires only artist; type='track' requires artist and track. Names are autocorrected by Last.fm."
        case .getCorrection:
            return "Ask Last.fm for the canonical (corrected) spelling of an artist (type='artist', artist only) or a track (type='track', artist and track). Returns the corrected names, or indicates that no correction was found."
        case .getTags:
            return "Get tags for an artist (artist only), album (artist and album), or track (artist and track). source='top' (default) returns the most popular community tags; source='user' returns personal tags from the authenticated user, or from username if provided. Note: for type='artist', source='top' returns the same personal tags as source='user' because Last.fm artist top tags are not exposed by this server."
        case .addTags:
            return "Add up to 10 personal tags to an artist (artist only), album (artist and album), or track (artist and track). Tags are additive and apply only to the authenticated user's profile; call authenticate first."
        case .removeTag:
            return "Remove a single personal tag from an artist (artist only), album (artist and album), or track (artist and track). Idempotent and affects only the authenticated user's tags; call authenticate first."
        case .getArtistTop:
            return "Get an artist's most popular albums (kind='albums') or tracks (kind='tracks'), ranked by Last.fm popularity. Artist names are autocorrected by Last.fm; results are paginated. No authentication required."
        case .getUserInfo:
            return "Get a Last.fm user's public profile, including registration date, total play count, and country. No authentication required."
        case .getUserRecentTracks:
            return "Get a user's listening history in reverse chronological order, including the currently playing track if any. Results are paginated; no authentication required."
        case .getUserTop:
            return "Get a user's most played artists (type='artists'), albums (type='albums'), or tracks (type='tracks'), or their most used tags (type='tags'). period selects the time window: '7day', '1month', '3month', '6month', '12month', or 'overall' (entire account history, the default); period does not apply to tags. No authentication required."
        case .getUserLovedTracks:
            return "Get the tracks a user has marked as loved on Last.fm, most recently loved first. Results are paginated; no authentication required."
        case .getUserFriends:
            return "List the Last.fm users that a given user has added as friends. Results are paginated; no authentication required."
        case .getUserPersonalTags:
            return "List the artists a user has tagged with a specific personal tag. Results are paginated; no authentication required."
        case .scrobble:
            return "Submit one or more played tracks (scrobbles) to the authenticated user's Last.fm profile; pass a single-element tracks array to scrobble one play. Each track requires artist and track; timestamp is Unix seconds when playback started (omit to use the current time); album, duration (seconds), and track_number are optional. Maximum 50 tracks per call; call authenticate first."
        case .updateNowPlaying:
            return "Set the authenticated user's 'now playing' track on Last.fm. This is shown on their profile until it expires or is replaced and does not create a scrobble; call authenticate first."
        case .loveTrack:
            return "Mark a track as loved (loved=true, the default) or remove it from loved tracks (loved=false) on the authenticated user's profile. Idempotent; call authenticate first."
        }
    }

    /// MCP tool annotations describing read-only/destructive/idempotent behavior.
    var annotations: Tool.Annotations {
        switch self {
        // Pure reads against the open world of the Last.fm API
        case .authStatus, .search, .getInfo, .getSimilar, .getCorrection, .getTags, .getArtistTop,
             .getUserInfo, .getUserRecentTracks, .getUserTop, .getUserLovedTracks, .getUserFriends, .getUserPersonalTags:
            return Tool.Annotations(
                title: title,
                readOnlyHint: true,
                openWorldHint: true
            )
        // Additive writes
        case .scrobble, .updateNowPlaying, .addTags:
            return Tool.Annotations(
                title: title,
                readOnlyHint: false,
                destructiveHint: false
            )
        // Additive and idempotent
        case .loveTrack:
            return Tool.Annotations(
                title: title,
                readOnlyHint: false,
                destructiveHint: false,
                idempotentHint: true
            )
        // Destructive but idempotent
        case .removeTag, .logout:
            return Tool.Annotations(
                title: title,
                destructiveHint: true,
                idempotentHint: true
            )
        case .authenticate:
            return Tool.Annotations(
                title: title,
                readOnlyHint: false,
                destructiveHint: false
            )
        }
    }

    // MARK: - Static Methods

    /// Get all tools for a specific category
    static func toolsForCategory(_ category: ToolCategory) -> [ToolName] {
        return allCases.filter { $0.category == category }
    }

    /// Get all tools that require authentication
    static var authenticationRequiredTools: [ToolName] {
        return allCases.filter { $0.requiresAuthentication }
    }

    /// Get all tools that don't require authentication
    static var publicTools: [ToolName] {
        return allCases.filter { !$0.requiresAuthentication }
    }
}
