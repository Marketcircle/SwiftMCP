//
//  MCPTool.swift
//  SwiftMCP
//
//  Created by Oliver Drobnik on 08.03.25.
//

import Foundation

/// Represents a tool that can be used by an AI model
public struct MCPTool: Sendable {
    /// The name of the tool
    public let name: String

    /// An optional human-readable title of the tool
    public let title: String?

    /// An optional description of the tool
    public let description: String?

    /// The JSON schema defining the tool's input parameters
    public let inputSchema: JSONSchema

    /// The JSON schema defining the tool's output, if available
    public let outputSchema: JSONSchema?

    /// Optional annotations providing hints about tool behavior (per MCP spec)
    public let annotations: MCPToolAnnotations?

    /// The page the tool shows its result in, and who can call the tool
    public let ui: MCPToolUI?

/**
	 Creates a new tool with the specified name, description, and input schema.

	 - Parameters:
	   - name: The name of the tool
       - title: An optional human-readable title of the tool
	   - description: An optional description of the tool
	   - inputSchema: The schema defining the function's input parameters
       - outputSchema: The schema defining the function's output, if available
       - annotations: Optional hints about tool behavior
       - ui: The tool's page and callers, if it sets any
	 */
    public init(
        name: String,
        title: String? = nil,
        description: String? = nil,
        inputSchema: JSONSchema,
        outputSchema: JSONSchema? = nil,
        annotations: MCPToolAnnotations? = nil,
        ui: MCPToolUI? = nil
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.outputSchema = outputSchema
        self.annotations = annotations
        self.ui = ui
    }
} 

/**
 Extension to make MCPTool conform to Codable
 */
extension MCPTool: Codable {
    // MARK: - Codable Implementation

    private enum CodingKeys: String, CodingKey {
        /// The tool's name.
        case name
        /// The human-readable title.
        case title
        /// The tool's description.
        case description
        /// The schema of the input.
        case inputSchema
        /// The schema of the output.
        case outputSchema
        /// The hints about the tool's behavior.
        case annotations
        /// The container of the tool's page and callers.
        case meta = "_meta"
    }

    /// The keys inside a tool's `_meta` object.
    private enum MetaKeys: String, CodingKey {
        /// The tool's page and callers.
        case ui
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        let title = try container.decodeIfPresent(String.self, forKey: .title)
        let description = try container.decodeIfPresent(String.self, forKey: .description)
        let inputSchema = try container.decode(JSONSchema.self, forKey: .inputSchema)
        let outputSchema = try container.decodeIfPresent(JSONSchema.self, forKey: .outputSchema)
        let annotations = try container.decodeIfPresent(MCPToolAnnotations.self, forKey: .annotations)

        let ui = container.contains(.meta)
            ? try container.nestedContainer(keyedBy: MetaKeys.self, forKey: .meta).decodeIfPresent(MCPToolUI.self, forKey: .ui)
            : nil

        self.init(name: name, title: title, description: description, inputSchema: inputSchema, outputSchema: outputSchema, annotations: annotations, ui: ui)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encode(inputSchema, forKey: .inputSchema)
        try container.encodeIfPresent(outputSchema, forKey: .outputSchema)
        try container.encodeIfPresent(annotations, forKey: .annotations)
        if let ui {
            var meta = container.nestedContainer(keyedBy: MetaKeys.self, forKey: .meta)
            try meta.encode(ui, forKey: .ui)
        }
    }
}
