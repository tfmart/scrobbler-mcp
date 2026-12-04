//
//  ToolCategory.swift
//  ScrobblerContext
//
//  Created by Tomas Martins on 24/05/25.
//


enum ToolCategory {
    case authentication
    case catalog
    case user
    case scrobble
    case unknown

    var description: String {
        switch self {
        case .authentication:
            return "Authentication & Session Management"
        case .catalog:
            return "Catalog Search & Metadata (Artists, Albums, Tracks)"
        case .user:
            return "User Data & Statistics"
        case .scrobble:
            return "Scrobbling & Now Playing"
        case .unknown:
            return "Unknown Category"
        }
    }
}
