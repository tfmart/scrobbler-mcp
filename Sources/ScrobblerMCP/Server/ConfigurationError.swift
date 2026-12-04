//
//  ConfigurationError.swift
//  scrobbler-mcp
//
//  Created by Tomas Martins on 24/05/25.
//

import Foundation

enum ConfigurationError: Error, LocalizedError {
    /// A source build with no bundled credentials and no environment override.
    case noCredentials
    /// Only one of LASTFM_API_KEY / LASTFM_SECRET_KEY was set.
    case incompleteEnvironment(missing: String)

    var errorDescription: String? {
        switch self {
        case .noCredentials:
            return "No Last.fm API credentials available. This build has no bundled credentials; set LASTFM_API_KEY and LASTFM_SECRET_KEY (create them at https://www.last.fm/api/account/create), or use a release binary."
        case .incompleteEnvironment(let missing):
            return "\(missing) is not set. Set both LASTFM_API_KEY and LASTFM_SECRET_KEY to use your own Last.fm API account, or neither to use the bundled one."
        }
    }
}
