//
//  LastFMService.swift
//  ScrobblerContext
//
//  Created by Tomas Martins on 17/05/25.
//

import Foundation
import MCP
@preconcurrency import ScrobbleKit
import Logging
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Core service wrapper for ScrobbleKit with enhanced authentication.
///
/// This service provides a comprehensive interface to Last.fm's API through the ScrobbleKit library,
/// with additional features for desktop-flow authentication, session management, and error handling.
///
/// ## Features
///
/// - **Secure Authentication**: Last.fm desktop auth flow with automatic session persistence
/// - **Comprehensive API Coverage**: Search, metadata, scrobbling, and user data operations
/// - **Session Management**: Automatic session restoration and validation
/// - **Error Handling**: Robust error handling with detailed logging
///
/// ## Authentication Flow
///
/// 1. Request a token (`auth.getToken`) and open the Last.fm authorization page in the browser
/// 2. User signs in to Last.fm and approves the application
/// 3. Poll `auth.getSession` until the token is exchanged for a session key
/// 4. Store session key securely for future use
///
/// ## Usage
///
/// ```swift
/// let service = LastFMService(apiKey: "key", secretKey: "secret")
/// 
/// // Authenticate user
/// try await service.setSessionKey(sessionKey)
/// 
/// // Search for artists
/// let artists = try await service.searchArtist(query: "Radiohead")
/// 
/// // Scrobble a track
/// try await service.scrobbleTrack(artist: "Queen", track: "Bohemian Rhapsody")
/// ```
final class LastFMService: Sendable {
    let manager: SBKManager
    let logger = Logger(label: "com.lastfm.mcp-server.service")
    
    // API credentials used to sign auth.* requests
    private let apiKey: String
    private let secretKey: String
    
    // Session management - using actor for thread safety
    private let sessionManager = SessionManager()
    
    // Session persistence
    private let persistenceManager = SessionPersistenceManager()
    
    init(apiKey: String, secretKey: String) {
        self.apiKey = apiKey
        self.secretKey = secretKey
        self.manager = SBKManager(apiKey: apiKey, secret: secretKey)
        logger.info("LastFM service initialized")
        
        // Try to restore session on startup
        Task {
            await restoreSessionIfAvailable()
        }
    }
    
    // MARK: - Public API Access
    
    // MARK: - Enhanced Authentication Methods
    
    /// Set session key directly (for OAuth flow)
    func setSessionKey(_ sessionKey: String) async throws {
        await sessionManager.setSessionKey(sessionKey)
        
        // Set the session key in ScrobbleKit manager
        await manager.setSessionKey(sessionKey)
        
        // Verify the session works by getting user info
        do {
            let userInfo = try await manager.getInfo(forUser: nil) // nil gets current authenticated user
            await sessionManager.setUsername(userInfo.username)
            
            // Save session for persistence
            try await persistenceManager.saveSession(sessionKey: sessionKey, username: userInfo.username)
            
            logger.info("Session key set and saved successfully for user: \(userInfo.username)")
        } catch {
            // Clear invalid session
            await sessionManager.clearSession()
            await manager.signOut()
            try? await persistenceManager.clearSession()
            logger.error("Invalid session key provided: \(error)")
            throw ToolError.authenticationFailed("Invalid session key: \(error.localizedDescription)")
        }
    }
    
    /// Check if user is currently authenticated
    func isAuthenticated() async -> Bool {
        guard let sessionKey = await sessionManager.getSessionKey(), !sessionKey.isEmpty else {
            return false
        }
        
        // Verify session is still valid by making a simple API call
        do {
            _ = try await manager.getInfo(forUser: nil)
            return true
        } catch {
            logger.warning("Session appears to be invalid: \(error)")
            await clearSession()
            return false
        }
    }
    
    /// Get current authenticated username
    func getCurrentUsername() async -> String? {
        guard await isAuthenticated() else { return nil }
        return await sessionManager.getUsername()
    }
    
    /// Clear current session
    func clearSession() async {
        await sessionManager.clearSession()
        await manager.signOut()
        
        // Also clear persisted session
        do {
            try await persistenceManager.clearSession()
            logger.info("Session cleared and removed from storage")
        } catch {
            logger.warning("Failed to clear persisted session: \(error)")
        }
    }
    
    /// Restore session from persistent storage if available
    func restoreSessionIfAvailable() async {
        do {
            guard let savedSession = try await persistenceManager.loadSession() else {
                logger.info("🔍 No saved session to restore")
                return
            }
            
            logger.info("🔄 Attempting to restore session for user: \(savedSession.username)")
            
            // Set the session in memory
            await sessionManager.setSessionKey(savedSession.sessionKey)
            await sessionManager.setUsername(savedSession.username)
            
            // Set in ScrobbleKit manager
            await manager.setSessionKey(savedSession.sessionKey)
            
            // Verify the session is still valid
            do {
                _ = try await manager.getInfo(forUser: nil)
                logger.info("✅ Session successfully restored for user: \(savedSession.username)")
            } catch {
                logger.warning("⚠️ Saved session is no longer valid, clearing: \(error)")
                await clearSession()
            }
            
        } catch {
            logger.error("❌ Failed to restore session: \(error)")
            // Clear any potentially corrupted session data
            try? await persistenceManager.clearSession()
        }
    }
    
    /// Check if there's a saved session available
    func hasSavedSession() async -> Bool {
        return await persistenceManager.hasSession()
    }
    
    // MARK: - Desktop Auth Flow

    /// Outcome of polling `auth.getSession` for a desktop-flow token.
    enum DesktopAuthStatus: Sendable {
        /// The user approved access; the session has been verified and persisted.
        case authorized(username: String)
        /// The user hasn't approved the token yet (Last.fm error 14).
        case pending
        /// The token expired or was rejected (errors 4 / 15); start over with a new token.
        case expired
    }

    /// Step 1 of Last.fm's desktop auth flow: fetch an unauthorized request token (`auth.getToken`).
    /// Tokens are valid for 60 minutes and can be exchanged for a session exactly once.
    func requestAuthToken() async throws -> String {
        let json = try await signedAuthRequest(method: "auth.getToken", params: [:])
        guard let token = json["token"] as? String, !token.isEmpty else {
            throw ToolError.authenticationFailed("Last.fm did not return an auth token")
        }
        return token
    }

    /// Step 2: the page where the user signs in to Last.fm and approves this app.
    func authorizationURL(for token: String) -> URL {
        var components = URLComponents(string: "https://www.last.fm/api/auth/")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "token", value: token)
        ]
        return components.url!
    }

    /// Step 3: try to exchange the token for a session (`auth.getSession`). Safe to call repeatedly
    /// while waiting for the user. On success the session is verified and saved to the Keychain.
    func completeDesktopAuth(token: String) async throws -> DesktopAuthStatus {
        do {
            let json = try await signedAuthRequest(method: "auth.getSession", params: ["token": token])
            guard let session = json["session"] as? [String: Any],
                  let sessionKey = session["key"] as? String else {
                throw ToolError.authenticationFailed("Invalid session data in Last.fm API response")
            }
            try await setSessionKey(sessionKey)
            let username = await sessionManager.getUsername() ?? (session["name"] as? String) ?? "unknown"
            logger.info("Desktop auth completed for user: \(username)")
            return .authorized(username: username)
        } catch LastFMAPIError.api(let code, _) where code == 14 {
            return .pending
        } catch LastFMAPIError.api(let code, _) where code == 4 || code == 15 {
            return .expired
        } catch let LastFMAPIError.api(code, message) {
            throw ToolError.authenticationFailed("Last.fm API error \(code): \(message)")
        }
    }

    private enum LastFMAPIError: Error, LocalizedError {
        case api(code: Int, message: String)

        var errorDescription: String? {
            switch self {
            case .api(let code, let message): return "Last.fm API error \(code): \(message)"
            }
        }
    }

    /// Performs a signed auth.* call. Never logs tokens, signatures or session keys.
    private func signedAuthRequest(method: String, params: [String: String]) async throws -> [String: Any] {
        var signed = params
        signed["api_key"] = apiKey
        signed["method"] = method
        let signature = createAPISignature(params: signed, secret: secretKey)

        var components = URLComponents(string: "https://ws.audioscrobbler.com/2.0/")!
        components.queryItems = signed.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            + [URLQueryItem(name: "api_sig", value: signature), URLQueryItem(name: "format", value: "json")]

        guard let url = components.url else {
            throw ToolError.authenticationFailed("Failed to construct Last.fm API request URL")
        }

        let data: Data
        do {
            (data, _) = try await URLSession.shared.data(from: url)
        } catch {
            throw ToolError.networkError("Could not reach Last.fm: \(error.localizedDescription)")
        }

        // Last.fm returns API errors as JSON with a non-200 status, so parse before checking the status.
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ToolError.authenticationFailed("Invalid response from Last.fm API (\(method))")
        }
        if let code = json["error"] as? Int {
            throw LastFMAPIError.api(code: code, message: json["message"] as? String ?? "Unknown error")
        }
        return json
    }

    /// Create API signature for Last.fm requests
    private func createAPISignature(params: [String: String], secret: String) -> String {
        // Sort parameters alphabetically and concatenate
        let sortedParams = params.sorted { $0.key < $1.key }
        let paramString = sortedParams.map { "\($0.key)\($0.value)" }.joined()
        let stringToSign = paramString + secret

        // Generate MD5 hash
        return stringToSign.md5Hash
    }

    // MARK: - Artist Services
    
    func searchArtist(query: String, limit: Int = 10, page: Int = 1) async throws -> [SBKArtist] {
        logger.info("Searching for artist: \(query) (limit: \(limit), page: \(page))")
        return try await manager.search(artist: query, limit: limit, page: page)
    }
    
    func getArtistInfo(name: String, autocorrect: Bool = true, username: String? = nil, language: String = "en") async throws -> SBKArtist {
        logger.info("Getting artist info for: \(name) (autocorrect: \(autocorrect), username: \(username ?? "none"), language: \(language))")
        
        // Convert string language code to SBKLanguageCode
        let languageCode = SBKLanguageCode(rawValue: language) ?? .english
        
        return try await manager.getInfo(
            forArtist: .artistName(name),
            autocorrect: autocorrect,
            username: username,
            language: languageCode
        )
    }
    
    func getSimilarArtists(name: String, limit: Int = 10, autocorrect: Bool = true) async throws -> [SBKSimilarArtist] {
        logger.info("Getting similar artists for: \(name) (limit: \(limit), autocorrect: \(autocorrect))")
        return try await manager.getSimilarArtists(.artistName(name), limit: limit, autoCorrect: autocorrect)
    }
    
    func addTagsToArtist(artist: String, tags: [String]) async throws -> Bool {
        guard await isAuthenticated() else {
            logger.error("Cannot add tags to artist: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Adding tags to artist: \(artist), tags: \(tags)")
        return try await manager.addTags(toArtist: artist, tags: tags)
    }
    
    func getCorrectedArtistName(artist: String) async throws -> SBKArtist? {
        logger.info("Getting corrected artist name for: \(artist)")
        return try await manager.getCorrectedArtistName(artist)
    }
    
    func getArtistTags(name: String, user: String? = nil, autocorrect: Bool = true) async throws -> [SBKTag] {
        logger.info("Getting tags for artist: \(name) (user: \(user ?? "all"), autocorrect: \(autocorrect))")
        return try await manager.getTags(forArtist: .artistName(name), user: user, autocorrect: autocorrect)
    }
    
    func getArtistTopAlbums(name: String, limit: Int = 50, page: Int = 1, autocorrect: Bool = true) async throws -> [SBKAlbum] {
        logger.info("Getting top albums for artist: \(name) (limit: \(limit), page: \(page), autocorrect: \(autocorrect))")
        return try await manager.getTopAlbums(forArtist: .artistName(name), limit: limit, page: page, autoCorrect: autocorrect)
    }
    
    func getArtistTopTracks(name: String, limit: Int = 50, page: Int = 1, autocorrect: Bool = true) async throws -> [SBKTrack] {
        logger.info("Getting top tracks for artist: \(name) (limit: \(limit), page: \(page), autocorrect: \(autocorrect))")
        return try await manager.getArtistTopTracks(.artistName(name), limit: limit, page: page, autoCorrect: autocorrect)
    }
    
    func removeTagFromArtist(artist: String, tag: String) async throws -> Bool {
        guard await isAuthenticated() else {
            logger.error("Cannot remove tag from artist: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Removing tag '\(tag)' from artist: \(artist)")
        return try await manager.removeTag(fromArtist: artist, tag: tag)
    }
    
    // MARK: - Album Services
    
    func searchAlbum(query: String, limit: Int = 10, page: Int = 1) async throws -> [SBKAlbum] {
        logger.info("Searching for album: \(query) (limit: \(limit), page: \(page))")
        return try await manager.search(album: query, page: page, limit: limit)
    }
    
    func getAlbumInfo(album: String, artist: String, autocorrect: Bool = true, username: String? = nil, language: String = "en") async throws -> SBKAlbum {
        logger.info("Getting album info for: \(album) by \(artist) (autocorrect: \(autocorrect), username: \(username ?? "none"), language: \(language))")
        
        // Convert string language code to SBKLanguageCode
        let languageCode = SBKLanguageCode(rawValue: language) ?? .english
        
        return try await manager.getInfo(
            forAlbum: .albumArtist(album: album, artist: artist),
            autoCorrect: autocorrect,
            username: username,
            languageCode: languageCode
        )
    }
    
    func addTagsToAlbum(album: String, artist: String, tags: [String]) async throws -> Bool {
        guard await isAuthenticated() else {
            logger.error("Cannot add tags to album: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Adding tags to album: \(album) by \(artist), tags: \(tags)")
        return try await manager.addTags(toAlbum: album, artist: artist, tags: tags)
    }
    
    func getAlbumTags(album: String, artist: String, autocorrect: Bool = true, username: String? = nil) async throws -> [SBKTag] {
        logger.info("Getting tags for album: \(album) by \(artist) (autocorrect: \(autocorrect), username: \(username ?? "none"))")
        return try await manager.getTags(forAlbum: .albumArtist(album: album, artist: artist), autoCorrect: autocorrect, username: username)
    }
    
    func getAlbumTopTags(album: String, artist: String, autocorrect: Bool = true) async throws -> [SBKTag] {
        logger.info("Getting top tags for album: \(album) by \(artist) (autocorrect: \(autocorrect))")
        return try await manager.getTopTags(forAlbum: .albumArtist(album: album, artist: artist), autoCorrect: autocorrect)
    }
    
    func removeTagFromAlbum(album: String, artist: String, tag: String) async throws -> Bool {
        guard await isAuthenticated() else {
            logger.error("Cannot remove tag from album: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Removing tag '\(tag)' from album: \(album) by \(artist)")
        return try await manager.removeTag(fromAlbum: album, artist: artist, tag: tag)
    }
    
    // MARK: - Track Services
    
    func searchTrack(query: String, artist: String? = nil, limit: Int = 10, page: Int = 1) async throws -> [SBKTrack] {
        if let artist = artist {
            logger.info("Searching for track: \(query) by \(artist) (limit: \(limit), page: \(page))")
        } else {
            logger.info("Searching for track: \(query) (limit: \(limit), page: \(page))")
        }
        // Note: ScrobbleKit uses page: 0 as default, but we'll convert from 1-based to 0-based
        let apiPage = max(0, page - 1)
        return try await manager.search(track: query, artist: artist, limit: limit, page: apiPage)
    }
    
    func getTrackInfo(track: String, artist: String, username: String? = nil, autocorrect: Bool = false) async throws -> SBKTrack {
        logger.info("Getting track info for: \(track) by \(artist) (username: \(username ?? "none"), autocorrect: \(autocorrect))")

        return try await manager.getInfo(
            forTrack: .trackInfo(track, artist: artist),
            username: username,
            autoCorrect: autocorrect
        )
    }
    
    func getSimilarTracks(track: String, artist: String, autocorrect: Bool = true, limit: Int? = nil) async throws -> [SBKSimilarTrack] {
        logger.info("Getting similar tracks for: \(track) by \(artist) (autocorrect: \(autocorrect), limit: \(limit?.description ?? "default"))")
        return try await manager.getSimilarTracks(.trackInfo(track, artist: artist), autoCorrect: autocorrect, limit: limit)
    }
    
    func getCorrectedTrackInfo(track: String, artist: String) async throws -> SBKTrack? {
        logger.info("Getting corrected track info for: \(track) by \(artist)")
        return try await manager.getCorrectedTrackInfo(for: track, by: artist)
    }
    
    func getTrackTags(track: String, artist: String, autocorrect: Bool = true, username: String? = nil) async throws -> [SBKTag] {
        logger.info("Getting tags for track: \(track) by \(artist) (autocorrect: \(autocorrect), username: \(username ?? "none"))")
        return try await manager.getTags(forTrack: .trackInfo(track, artist: artist), autoCorrect: autocorrect, username: username)
    }
    
    func getTrackTopTags(track: String, artist: String, autocorrect: Bool = true) async throws -> [SBKTag] {
        logger.info("Getting top tags for track: \(track) by \(artist) (autocorrect: \(autocorrect))")
        return try await manager.getTopTagsForTrack(searchMethod: .trackInfo(track, artist: artist), autoCorrect: autocorrect)
    }
    
    func addTagsToTrack(track: String, artist: String, tags: [String]) async throws -> Bool {
        guard await isAuthenticated() else {
            logger.error("Cannot add tags to track: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Adding tags to track: \(track) by \(artist), tags: \(tags)")
        return try await manager.addTags(toTrack: track, artist: artist, tags: tags)
    }
    
    func removeTagFromTrack(track: String, artist: String, tag: String) async throws -> Bool {
        guard await isAuthenticated() else {
            logger.error("Cannot remove tag from track: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Removing tag '\(tag)' from track: \(track) by \(artist)")
        return try await manager.removeTag(fromTrack: track, artist: artist, tag: tag)
    }
    
    // MARK: - User Services
    
    func getUserRecentTracks(
        user: String,
        limit: Int = 50,
        page: Int = 1,
        startDate: Date? = nil,
        extended: Bool = false,
        endDate: Date? = nil
    ) async throws -> SBKSearchResult<SBKScrobbledTrack> {
        logger.info("Getting recent tracks for user: \(user) (limit: \(limit), page: \(page))")
        
        if let startDate = startDate {
            logger.info("Start date filter: \(startDate)")
        }
        if let endDate = endDate {
            logger.info("End date filter: \(endDate)")
        }
        if extended {
            logger.info("Extended data requested")
        }
        
        return try await manager.getRecentTracks(
            fromUser: user,
            limit: limit,
            page: page,
            startDate: startDate,
            extended: extended,
            endDate: endDate
        )
    }
    
    func getUserTopArtists(user: String, period: String = "overall", limit: Int = 10, page: Int = 1) async throws -> SBKSearchResult<SBKArtist> {
        logger.info("Getting top artists for user: \(user) (period: \(period), limit: \(limit), page: \(page))")
        
        // Convert string period to SBKSearchPeriod
        let searchPeriod = convertStringToPeriod(period)
        
        return try await manager.getTopArtists(forUser: user, period: searchPeriod, limit: limit, page: page)
    }
    
    func getUserTopTracks(user: String, period: String = "overall", limit: Int = 10, page: Int = 1) async throws -> SBKSearchResult<SBKTrack> {
        logger.info("Getting top tracks for user: \(user) (period: \(period), limit: \(limit), page: \(page))")
        
        // Convert string period to SBKSearchPeriod
        let searchPeriod = convertStringToPeriod(period)
        
        return try await manager.getTopTracks(forUser: user, period: searchPeriod, limit: limit, page: page)
    }
    
    // MARK: - Helper Methods
    
    private func convertStringToPeriod(_ period: String) -> SBKSearchPeriod {
        switch period.lowercased() {
        case "7day", "7days":
            return .sevenDays
        case "1month", "1months":
            return .oneMonth
        case "3month", "3months":
            return .threeMonths
        case "6month", "6months":
            return .sixMonths
        case "12month", "12months":
            return .twelveMonths
        case "overall":
            return .overall
        default:
            logger.warning("Unknown period '\(period)', defaulting to 'overall'")
            return .overall
        }
    }
    
    func getUserInfo(username: String) async throws -> SBKUser {
        logger.info("Getting user info for: \(username)")
        return try await manager.getInfo(forUser: username)
    }
    
    func getUserFriends(user: String, recentTracks: Bool = false, limit: Int = 50, page: Int = 1) async throws -> [SBKUser] {
        logger.info("Getting friends for user: \(user) (recentTracks: \(recentTracks), limit: \(limit), page: \(page))")
        return try await manager.getFriends(for: user, recentTracks: recentTracks, limit: limit, page: page)
    }
    
    func getUserLovedTracks(user: String, limit: Int = 50, page: Int = 1) async throws -> SBKLovedTracks {
        logger.info("Getting loved tracks for user: \(user) (limit: \(limit), page: \(page))")
        return try await manager.getLovedTracks(fromUser: user, limit: limit, page: page)
    }
    
    func getUserPersonalTagsForArtists(user: String, tag: String, limit: Int = 50, page: Int = 1) async throws -> SBKSearchResult<SBKArtist> {
        logger.info("Getting personal tags for artists from user: \(user), tag: \(tag) (limit: \(limit), page: \(page))")
        return try await manager.getPersonalTagsForArtists(fromUser: user, tag: tag, limit: limit, page: page)
    }
    
    func getUserTopAlbums(user: String, period: String = "overall", limit: Int = 50, page: Int = 1) async throws -> SBKSearchResult<SBKAlbum> {
        logger.info("Getting top albums for user: \(user) (period: \(period), limit: \(limit), page: \(page))")
        
        // Convert string period to SBKSearchPeriod
        let searchPeriod = convertStringToPeriod(period)
        
        return try await manager.getTopAlbums(forUser: user, period: searchPeriod, limit: limit, page: page)
    }
    
    func getUserTopTags(user: String, limit: Int? = nil) async throws -> SBKSearchResult<SBKTag> {
        logger.info("Getting top tags for user: \(user) (limit: \(limit?.description ?? "default"))")
        return try await manager.getTopTags(forUser: user, limit: limit)
    }
    
    // MARK: - Love/Unlove Services
    
    func loveTrack(track: String, artist: String) async throws {
        guard await isAuthenticated() else {
            logger.error("Cannot love track: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Loving track: \(track) by \(artist)")
        try await manager.loveTrack(track: track, artist: artist)
        logger.info("Successfully loved: \(track) by \(artist)")
    }
    
    func unloveTrack(track: String, artist: String) async throws {
        guard await isAuthenticated() else {
            logger.error("Cannot unlove track: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Unloving track: \(track) by \(artist)")
        try await manager.unloveTrack(track: track, artist: artist)
        logger.info("Successfully unloved: \(track) by \(artist)")
    }
    
    // MARK: - Scrobbling Services
    
    func scrobbleTrack(
        artist: String,
        track: String,
        timestamp: Date? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int? = nil,
        duration: Int? = nil,
        chosenByUser: Bool? = nil,
        mbid: String? = nil
    ) async throws -> Bool {
        guard await isAuthenticated() else {
            logger.error("Cannot scrobble: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Scrobbling track: \(track) by \(artist)")
        
        let trackToScrobble = SBKTrackToScrobble(
            artist: artist,
            track: track,
            timestamp: timestamp ?? Date(),
            album: album,
            albumArtist: albumArtist,
            trackNumber: trackNumber,
            duration: duration,
            chosenByUser: chosenByUser,
            mbid: mbid
        )
        
        let response = try await manager.scrobble(tracks: [trackToScrobble])
        let success = response.isCompletelySuccessful
        
        if success {
            logger.info("Successfully scrobbled: \(track) by \(artist)")
        } else {
            logger.warning("Scrobble partially failed for: \(track) by \(artist)")
        }
        
        return success
    }
    
    func scrobbleMultipleTracks(_ tracks: [SBKTrackToScrobble]) async throws -> SBKScrobbleResponse {
        guard await isAuthenticated() else {
            logger.error("Cannot scrobble multiple tracks: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Scrobbling \(tracks.count) tracks")
        
        let response = try await manager.scrobble(tracks: tracks)
        
        let successCount = response.acceptedCount
        let failureCount = tracks.count - successCount
        
        if response.isCompletelySuccessful {
            logger.info("Successfully scrobbled all \(tracks.count) tracks")
        } else if successCount > 0 {
            logger.warning("Partially successful: \(successCount) succeeded, \(failureCount) failed")
        } else {
            logger.error("Failed to scrobble all \(tracks.count) tracks")
        }
        
        return response
    }
    
    func updateNowPlaying(
        artist: String,
        track: String,
        album: String? = nil,
        trackNumber: Int? = nil,
        context: String? = nil,
        mbid: String? = nil,
        duration: Int? = nil,
        albumArtist: String? = nil
    ) async throws -> Bool {
        guard await isAuthenticated() else {
            logger.error("Cannot update now playing: User is not authenticated")
            throw ToolError.authenticationRequired
        }
        
        logger.info("Updating now playing: \(track) by \(artist)")
        
        do {
            _ = try await manager.updateNowPlaying(
                artist: artist,
                track: track,
                album: album,
                trackNumber: trackNumber,
                context: context,
                mbid: mbid,
                duration: duration,
                albumArtist: albumArtist
            )
            logger.info("Successfully updated now playing: \(track) by \(artist)")
            return true
        } catch {
            logger.error("Failed to update now playing: \(error)")
            throw error
        }
    }
    
    // MARK: - Utility Methods
    
    func validateService() async throws {
        logger.info("Validating Last.fm service connection")
        do {
            // Try to get top tags - this doesn't require authentication
            _ = try await manager.getTopTags()
            logger.info("Service validation successful")
        } catch {
            logger.error("Service validation failed: \(error)")
            throw ToolError.lastFMError("Failed to connect to Last.fm service: \(error.localizedDescription)")
        }
    }
}
