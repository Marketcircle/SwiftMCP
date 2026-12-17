//
//  MCPToolMetadata.swift
//  SwiftMCP
//
//  Created by Oliver Drobnik on 08.03.25.
//

import Foundation

/// Metadata about a tool function
public struct MCPToolMetadata: Sendable {
    /// The common function metadata
    public let functionMetadata: MCPFunctionMetadata

    /// Whether the function's actions are consequential (defaults to true)
    public let isConsequential: Bool

    /// Optional annotations providing hints about tool behavior (per MCP spec)
    public let annotations: MCPToolAnnotations?

    /// The page the tool shows its result in, and who can call the tool
    public let ui: MCPToolUI?

/**
     Creates a new MCPToolMetadata instance.

     - Parameters:
       - name: The name of the function
       - title: A human-readable title for the tool
       - description: A description of the function's purpose
       - parameters: The parameters of the function
       - returnType: The return type of the function, if any
       - returnTypeDescription: A description of what the function returns
       - isAsync: Whether the function is asynchronous
       - isThrowing: Whether the function can throw errors
       - isConsequential: Whether the function's actions are consequential
       - annotations: Optional hints about tool behavior
       - ui: The tool's page and callers, if it sets any
     */
    public init(
        name: String,
        title: String? = nil,
        description: String? = nil,
        parameters: [MCPParameterInfo],
        returnType: Sendable.Type? = nil,
        returnTypeDescription: String? = nil,
        isAsync: Bool = false,
        isThrowing: Bool = false,
        isConsequential: Bool = true,
        annotations: MCPToolAnnotations? = nil,
        ui: MCPToolUI? = nil
    ) {
        self.functionMetadata = MCPFunctionMetadata(
            name: name,
            title: title,
            description: description,
            parameters: parameters,
            returnType: returnType,
            returnTypeDescription: returnTypeDescription,
            isAsync: isAsync,
            isThrowing: isThrowing
        )
        self.isConsequential = isConsequential
        self.annotations = annotations
        self.ui = ui == MCPToolUI() ? nil : ui
    }

    // Convenience accessors for common properties
    public var name: String { functionMetadata.name }
    public var title: String? { functionMetadata.title }
    public var description: String? { functionMetadata.description }
    public var parameters: [MCPParameterInfo] { functionMetadata.parameters }
    public var returnType: Sendable.Type? { functionMetadata.returnType }
    public var returnTypeDescription: String? { functionMetadata.returnTypeDescription }
    public var isAsync: Bool { functionMetadata.isAsync }
    public var isThrowing: Bool { functionMetadata.isThrowing }

    /// Computed isConsequential based on annotations hints.
    /// Rule: consequential = NOT .readOnly OR .destructive
    /// - If `destructiveHint` is true (with or without `.readOnly`), returns true
    /// - If `readOnlyHint` is set, returns its opposite
    /// - Otherwise falls back to the `isConsequential` property
    public var computedIsConsequential: Bool {
        if annotations?.destructiveHint == true {
            return true
        }
        if let readOnly = annotations?.readOnlyHint {
            return !readOnly
        }
        return isConsequential
    }

    /// A Boolean value indicating whether the AI model can call the tool.
    public var isVisibleToModel: Bool {
        ui?.isVisibleToModel ?? true
    }

    /// Enriches a dictionary of arguments with default values and throws if a required parameter is missing
    public func enrichArguments(_ arguments: JSONDictionary) throws -> JSONDictionary {
        return try functionMetadata.enrichArguments(arguments)
    }

    /// Returns a copy of this metadata with a different tool name.
    ///
    /// Used by `@MCPServer(toolNaming:)` to apply a server-level naming
    /// convention while preserving all other metadata.
    public func renamed(_ newName: String) -> MCPToolMetadata {
        MCPToolMetadata(
            name: newName,
            title: title,
            description: description,
            parameters: parameters,
            returnType: returnType,
            returnTypeDescription: returnTypeDescription,
            isAsync: isAsync,
            isThrowing: isThrowing,
            isConsequential: isConsequential,
            annotations: annotations,
            ui: ui
        )
    }
} 
