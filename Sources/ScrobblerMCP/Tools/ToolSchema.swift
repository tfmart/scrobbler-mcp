//
//  ToolSchema.swift
//  ScrobblerContext
//
//  JSON Schema construction helpers for MCP tool input schemas,
//  plus a convenience initializer that wires a ToolName's title,
//  description, and annotations into the MCP Tool definition.
//

import Foundation
import MCP

/// Helpers for building JSON Schema fragments as MCP `Value`s.
enum ToolSchema {
    /// Build an object schema with the given properties and required keys.
    static func object(properties: [String: Value], required: [String] = []) -> Value {
        return .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array(required.map { .string($0) })
        ])
    }

    /// Build a string property schema, optionally constrained to an enum.
    static func string(_ description: String, enumValues: [String]? = nil, defaultValue: String? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("string"),
            "description": .string(description)
        ]
        if let enumValues {
            schema["enum"] = .array(enumValues.map { .string($0) })
        }
        if let defaultValue {
            schema["default"] = .string(defaultValue)
        }
        return .object(schema)
    }

    /// Build an integer property schema with optional bounds and default.
    static func integer(_ description: String, minimum: Int? = nil, maximum: Int? = nil, defaultValue: Int? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("integer"),
            "description": .string(description)
        ]
        if let minimum {
            schema["minimum"] = .int(minimum)
        }
        if let maximum {
            schema["maximum"] = .int(maximum)
        }
        if let defaultValue {
            schema["default"] = .int(defaultValue)
        }
        return .object(schema)
    }

    /// Build a boolean property schema with an optional default.
    static func boolean(_ description: String, defaultValue: Bool? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("boolean"),
            "description": .string(description)
        ]
        if let defaultValue {
            schema["default"] = .bool(defaultValue)
        }
        return .object(schema)
    }

    /// Build an array property schema.
    static func array(_ description: String, items: Value, maxItems: Int? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("array"),
            "description": .string(description),
            "items": items
        ]
        if let maxItems {
            schema["maxItems"] = .int(maxItems)
        }
        return .object(schema)
    }
}

extension Tool {
    /// Create an MCP tool from a `ToolName`, pulling its title, description,
    /// and annotations from the enum so every tool is consistently documented.
    init(_ name: ToolName, schema: Value) {
        self.init(
            name: name.rawValue,
            title: name.title,
            description: name.description,
            inputSchema: schema,
            annotations: name.annotations
        )
    }
}
