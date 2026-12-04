//
//  AuthTools.swift
//  scrobbler-mcp
//
//  Created by Tomas Martins on 25/05/25.
//

import Foundation
import MCP
import Logging

/// Authentication tools: "Sign in with Last.fm" in the browser using Last.fm's desktop auth flow.
///
/// 1. `authenticate` fetches a token, opens `last.fm/api/auth?token=…` in the browser and polls
///    `auth.getSession` for a bounded time (many MCP clients time out tool calls after ~60s).
/// 2. If the user hasn't approved yet, it returns `authorization_pending`; the pending token is kept
///    in memory and `auth_status` (or another `authenticate` call) finishes the exchange.
///
/// No local HTTP server, port or callback URL is involved.
struct AuthTools {
    private let lastFMService: LastFMService
    private let logger = Logger(label: "com.lastfm.mcp-server.auth")

    /// The in-flight sign-in, shared across tool calls for the lifetime of the process.
    private static let pendingAuth = PendingAuthStore()

    static let defaultWaitSeconds = 45
    static let maxWaitSeconds = 240
    private static let pollInterval: UInt64 = 3_000_000_000

    init(lastFMService: LastFMService) {
        self.lastFMService = lastFMService
    }

    // MARK: - Tool Creation

    static func createTools() -> [Tool] {
        return [
            createAuthenticateTool(),
            createAuthStatusTool(),
            createLogoutTool()
        ]
    }

    private static func createAuthenticateTool() -> Tool {
        return Tool(
            .authenticate,
            schema: ToolSchema.object(
                properties: [
                    "auto_open": ToolSchema.boolean(
                        "Open the Last.fm sign-in page in the default browser. Set false to only return auth_url (e.g. on a headless machine).",
                        defaultValue: true
                    ),
                    "wait_seconds": ToolSchema.integer(
                        "How long to wait for the user to approve access before returning authorization_pending. Call auth_status afterwards to finish signing in.",
                        minimum: 0,
                        maximum: maxWaitSeconds,
                        defaultValue: defaultWaitSeconds
                    ),
                    "session_key": ToolSchema.string(
                        "Existing Last.fm session key. If provided, it is set directly and the browser sign-in is skipped."
                    )
                ]
            )
        )
    }

    private static func createAuthStatusTool() -> Tool {
        return Tool(
            .authStatus,
            schema: ToolSchema.object(properties: [:])
        )
    }

    private static func createLogoutTool() -> Tool {
        return Tool(
            .logout,
            schema: ToolSchema.object(properties: [:])
        )
    }

    // MARK: - Tool Execution

    func execute(toolName: ToolName, arguments: [String: (any Sendable)]) async throws -> ToolResult {
        logger.info("Executing authentication tool: \(toolName.rawValue)")

        switch toolName {
        case .authenticate:
            if let sessionKey = arguments.getString(for: "session_key"), !sessionKey.isEmpty {
                return try await executeSetSessionKey(sessionKey)
            }
            return try await executeBrowserSignIn(arguments: arguments)
        case .authStatus:
            return try await executeAuthStatus()
        case .logout:
            return try await executeLogout()
        default:
            throw ToolError.lastFMError("Unknown authentication tool: \(toolName.rawValue)")
        }
    }

    // MARK: - Browser Sign-In

    private func executeBrowserSignIn(arguments: [String: (any Sendable)]) async throws -> ToolResult {
        let autoOpen = arguments.getBool(for: "auto_open") ?? true
        let waitSeconds = try arguments.getValidatedInt(
            for: "wait_seconds", min: 0, max: Self.maxWaitSeconds, default: Self.defaultWaitSeconds
        ) ?? Self.defaultWaitSeconds

        if let username = await lastFMService.getCurrentUsername() {
            await Self.pendingAuth.clear()
            var result = ResponseFormatters.formatAuthenticationResult(true, username: username)
            result["message"] = "Already signed in to Last.fm as \(username). Call logout first to switch accounts."
            return ToolResult.success(data: result)
        }

        do {
            // Reuse an in-flight token so a repeated call doesn't invalidate the page the user has open.
            var pending = await Self.pendingAuth.current()
            if let existing = pending {
                switch try await lastFMService.completeDesktopAuth(token: existing.token) {
                case .authorized(let username):
                    await Self.pendingAuth.clear()
                    return signedIn(username)
                case .pending:
                    break
                case .expired:
                    await Self.pendingAuth.clear()
                    pending = nil
                }
            }

            let auth: PendingAuth
            if let pending {
                auth = pending
            } else {
                let token = try await lastFMService.requestAuthToken()
                auth = await Self.pendingAuth.start(token: token, url: lastFMService.authorizationURL(for: token))
            }

            let browserOpened = autoOpen && openInBrowser(auth.url)
            logger.info("⏳ Waiting up to \(waitSeconds)s for the user to approve access on Last.fm")

            let deadline = Date().addingTimeInterval(TimeInterval(waitSeconds))
            while Date() < deadline {
                try await Task.sleep(nanoseconds: Self.pollInterval)
                switch try await lastFMService.completeDesktopAuth(token: auth.token) {
                case .authorized(let username):
                    await Self.pendingAuth.clear()
                    return signedIn(username)
                case .pending:
                    continue
                case .expired:
                    await Self.pendingAuth.clear()
                    return ToolResult.failure(error: "The Last.fm sign-in link expired. Call authenticate again to get a new one.")
                }
            }

            return ToolResult.success(data: pendingResult(auth, browserOpened: browserOpened))
        } catch is CancellationError {
            // Keep the pending token: the user may still approve, and auth_status will pick it up.
            return ToolResult.failure(error: "Sign-in was cancelled before Last.fm confirmed it. If you approved access, call auth_status to finish.")
        } catch {
            logger.error("❌ Browser sign-in failed: \(error.localizedDescription)")
            return ToolResult.failure(error: "Sign-in with Last.fm failed: \(error.localizedDescription)")
        }
    }

    private func signedIn(_ username: String) -> ToolResult {
        var result = ResponseFormatters.formatAuthenticationResult(true, username: username)
        result["message"] = "Signed in to Last.fm as \(username). The session is saved, so this is only needed once."
        return ToolResult.success(data: result)
    }

    private func pendingResult(_ auth: PendingAuth, browserOpened: Bool) -> [String: (any Sendable)] {
        let opened = browserOpened
            ? "A Last.fm sign-in page was opened in the browser."
            : "Open auth_url in a browser."
        return [
            "authenticated": false,
            "status": "authorization_pending",
            "auth_url": auth.url.absoluteString,
            "browser_opened": browserOpened,
            "expires_at": ISO8601DateFormatter().string(from: auth.expiresAt),
            "message": "\(opened) Sign in and click 'Yes, allow access', then call auth_status to finish signing in."
        ]
    }

    private func executeSetSessionKey(_ sessionKey: String) async throws -> ToolResult {
        do {
            try await lastFMService.setSessionKey(sessionKey)
            await Self.pendingAuth.clear()
            let username = await lastFMService.getCurrentUsername()
            logger.info("Session key set successfully for user: \(username ?? "unknown")")
            return ToolResult.success(data: ResponseFormatters.formatAuthenticationResult(true, username: username))
        } catch {
            logger.error("Failed to set session key: \(error.localizedDescription)")
            return ToolResult.failure(error: "Failed to set session key: \(error.localizedDescription)")
        }
    }

    // MARK: - Status / Logout

    private func executeAuthStatus() async throws -> ToolResult {
        var isAuthenticated = await lastFMService.isAuthenticated()
        var sessionRestored = false
        var signInCompleted = false

        if !isAuthenticated {
            logger.info("🔄 Not authenticated; attempting to restore saved session...")
            await lastFMService.restoreSessionIfAvailable()
            isAuthenticated = await lastFMService.isAuthenticated()
            sessionRestored = isAuthenticated
        }

        // Finish a browser sign-in started by authenticate.
        var stillPending: PendingAuth?
        if !isAuthenticated, let pending = await Self.pendingAuth.current() {
            do {
                switch try await lastFMService.completeDesktopAuth(token: pending.token) {
                case .authorized:
                    await Self.pendingAuth.clear()
                    isAuthenticated = true
                    signInCompleted = true
                case .pending:
                    stillPending = pending
                case .expired:
                    await Self.pendingAuth.clear()
                }
            } catch {
                logger.warning("Could not check pending sign-in: \(error.localizedDescription)")
                stillPending = pending
            }
        }

        var result: [String: (any Sendable)] = [
            "authenticated": isAuthenticated,
            "has_saved_session": await lastFMService.hasSavedSession(),
            "session_restored": sessionRestored,
            "timestamp": Date().timeIntervalSince1970
        ]

        if isAuthenticated {
            if let username = await lastFMService.getCurrentUsername() {
                result["user"] = username
                result["message"] = signInCompleted
                    ? "Signed in to Last.fm as \(username)."
                    : sessionRestored
                        ? "Session restored from saved data. Authenticated as \(username)"
                        : "Authenticated as \(username)"
            } else {
                result["message"] = "Authenticated but username unavailable"
            }
        } else if let stillPending {
            result["status"] = "authorization_pending"
            result["auth_url"] = stillPending.url.absoluteString
            result["message"] = "Waiting for you to approve access on Last.fm. Open auth_url if the page isn't open, click 'Yes, allow access', then call auth_status again."
        } else {
            result["message"] = "Not signed in. Use 'authenticate' to sign in with Last.fm in the browser."
        }

        return ToolResult.success(data: result)
    }

    private func executeLogout() async throws -> ToolResult {
        let currentUsername = await lastFMService.getCurrentUsername()
        await lastFMService.clearSession()
        await Self.pendingAuth.clear()

        logger.info("User logged out successfully: \(currentUsername ?? "unknown")")

        let result: [String: (any Sendable)] = [
            "logged_out": true,
            "previous_user": currentUsername ?? "unknown",
            "message": "Successfully logged out from Last.fm",
            "timestamp": Date().timeIntervalSince1970
        ]
        return ToolResult.success(data: result)
    }

    // MARK: - Browser

    /// Opens a URL in the default browser. The child's stdout/stderr go to /dev/null because
    /// stdout carries MCP JSON-RPC and must never receive stray output.
    private func openInBrowser(_ url: URL) -> Bool {
        let process = Process()
        #if os(macOS)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = [url.absoluteString]
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["xdg-open", url.absoluteString]
        #endif
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            return true
        } catch {
            logger.warning("Could not open the browser: \(error.localizedDescription)")
            return false
        }
    }
}

// MARK: - Pending Sign-In State

struct PendingAuth: Sendable {
    let token: String
    let url: URL
    let expiresAt: Date
}

/// Holds the single in-flight desktop-auth token. Last.fm tokens live 60 minutes; we treat them
/// as expired a little early so we never hand out a link that dies mid-approval.
actor PendingAuthStore {
    private static let lifetime: TimeInterval = 55 * 60
    private var pending: PendingAuth?

    func start(token: String, url: URL) -> PendingAuth {
        let auth = PendingAuth(token: token, url: url, expiresAt: Date().addingTimeInterval(Self.lifetime))
        pending = auth
        return auth
    }

    func current() -> PendingAuth? {
        guard let pending, pending.expiresAt > Date() else {
            pending = nil
            return nil
        }
        return pending
    }

    func clear() {
        pending = nil
    }
}
