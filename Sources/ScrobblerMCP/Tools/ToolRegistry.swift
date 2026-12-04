//
//  ToolRegistry.swift
//  ScrobblerContext
//
//  Created by Tomas Martins on 17/05/25.
//

import Foundation
import MCP
import Logging

/// Registry for managing all available MCP tools
struct ToolRegistry {
    private let logger = Logger(label: "com.lastfm.mcp-server.registry")

    // MARK: - Tool Categories

    private let authTools: AuthTools
    private let catalogTools: CatalogTools
    private let userTools: UserTools
    private let scrobbleTools: ScrobbleTools

    init(lastFMService: LastFMService) {
        self.authTools = AuthTools(lastFMService: lastFMService)
        self.catalogTools = CatalogTools(lastFMService: lastFMService)
        self.userTools = UserTools(lastFMService: lastFMService)
        self.scrobbleTools = ScrobbleTools(lastFMService: lastFMService)
        logger.info("Tool registry initialized with Auth, Catalog, User, and Scrobble tools")
    }

    // MARK: - Public Interface

    /// Returns all available tools across all categories
    func getAllTools() -> [Tool] {
        var allTools: [Tool] = []
        allTools.append(contentsOf: AuthTools.createTools())
        allTools.append(contentsOf: CatalogTools.createTools())
        allTools.append(contentsOf: UserTools.createTools())
        allTools.append(contentsOf: ScrobbleTools.createTools())

        logger.info("Registered \(allTools.count) tools total")
        return allTools
    }

    /// Returns tools for a specific category
    func getToolsForCategory(_ category: ToolCategory) -> [Tool] {
        switch category {
        case .authentication:
            return AuthTools.createTools()
        case .catalog:
            return CatalogTools.createTools()
        case .user:
            return UserTools.createTools()
        case .scrobble:
            return ScrobbleTools.createTools()
        case .unknown:
            logger.warning("Requested tools for unknown category: \(category.description)")
            return []
        }
    }

    /// Execute a tool by name
    func executeTool(name: String, arguments: [String: (any Sendable)]) async throws -> ToolResult {
        logger.info("Executing tool: \(name)")

        guard let toolName = ToolName(rawValue: name) else {
            logger.error("Unknown tool requested: \(name)")
            throw ToolError.lastFMError("Unknown tool: \(name). Available tools: \(ToolName.allCases.map(\.rawValue).joined(separator: ", "))")
        }

        switch toolName.category {
        case .authentication:
            return try await authTools.execute(toolName: toolName, arguments: arguments)
        case .catalog:
            return try await catalogTools.execute(toolName: toolName, arguments: arguments)
        case .user:
            return try await userTools.execute(toolName: toolName, arguments: arguments)
        case .scrobble:
            return try await scrobbleTools.execute(toolName: toolName, arguments: arguments)
        case .unknown:
            logger.error("Unknown tool category for: \(name)")
            throw ToolError.lastFMError("Unknown tool category: \(name)")
        }
    }
}
