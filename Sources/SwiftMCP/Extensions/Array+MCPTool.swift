//
//  Array+MCPTool.swift
//  SwiftMCP
//
//  Created by Oliver Drobnik on 08.03.25.
//

import Foundation

extension Array where Element == MCPToolMetadata {
    /// Returns the tools as a client sees them.
    ///
    /// - Parameter supportsUI: Whether the client can show pages. Without support, the list has no page
    ///   addresses and no tools that only a page can call.
    public func convertedToTools(supportsUI: Bool = true) -> [MCPTool] {
        let tools = supportsUI ? self : filter(\.isVisibleToModel)
        return tools.map { meta in
            // Create properties for the JSON schema
            let properties = Dictionary(uniqueKeysWithValues: meta.parameters.map { param in
                return (param.name, param.schema)
            })

            // Determine which parameters are required using the isRequired property
            let required = meta.parameters.filter { $0.isRequired }.map { $0.name }

            // Create the input schema
            let hasParameters = !properties.isEmpty
            let inputSchema = JSONSchema.object(JSONSchema.Object(
                properties: properties,
                required: required,
                description: hasParameters ? meta.description : nil,
                additionalProperties: hasParameters ? nil : false
            ))
            let outputSchema = meta.outputSchema

            // Create and return the tool
            return MCPTool(
                name: meta.name,
                title: meta.title,
                description: meta.description,
                inputSchema: inputSchema,
                outputSchema: outputSchema,
                annotations: meta.annotations,
                ui: supportsUI ? meta.ui : nil
            )
        }
    }
} 
