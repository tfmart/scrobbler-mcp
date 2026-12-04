//
//  Configuration.swift
//  scrobbler-mcp
//
//  Created by Tomas Martins on 17/05/25.
//

import Foundation

struct Configuration {
    /// Where the Last.fm API credentials came from.
    enum CredentialSource: String {
        /// Credentials embedded in the release binary (the default "Sign in with Last.fm" experience).
        case bundled
        /// LASTFM_API_KEY / LASTFM_SECRET_KEY set by the user, overriding the bundled app.
        case environment
    }

    let apiKey: String
    let secretKey: String
    let credentialSource: CredentialSource
    let serverName = "scrobbler-mcp"
    let serverVersion = "2.0.0"

    init(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let envKey = environment["LASTFM_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let envSecret = environment["LASTFM_SECRET_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        switch (envKey.isEmpty, envSecret.isEmpty) {
        case (false, false):
            apiKey = envKey
            secretKey = envSecret
            credentialSource = .environment
        case (true, true):
            guard let bundled = Self.bundledCredentials() else {
                throw ConfigurationError.noCredentials
            }
            apiKey = bundled.apiKey
            secretKey = bundled.secret
            credentialSource = .bundled
        default:
            // Only one of the pair is set: almost certainly a config mistake, so fail loudly
            // rather than silently mixing the user's key with the bundled secret.
            throw ConfigurationError.incompleteEnvironment(missing: envKey.isEmpty ? "LASTFM_API_KEY" : "LASTFM_SECRET_KEY")
        }
    }

    /// Decodes the credentials embedded at release time, or nil for source builds.
    static func bundledCredentials() -> (apiKey: String, secret: String)? {
        let mask = BundledCredentials.mask
        guard !mask.isEmpty,
              !BundledCredentials.apiKey.isEmpty,
              !BundledCredentials.sharedSecret.isEmpty else {
            return nil
        }

        func unmask(_ bytes: [UInt8]) -> String? {
            guard bytes.count <= mask.count else { return nil }
            return String(bytes: bytes.enumerated().map { $0.element ^ mask[$0.offset] }, encoding: .utf8)
        }

        guard let key = unmask(BundledCredentials.apiKey),
              let secret = unmask(BundledCredentials.sharedSecret) else {
            return nil
        }
        return (key, secret)
    }
}
