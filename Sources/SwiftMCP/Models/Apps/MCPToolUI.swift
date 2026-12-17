//
//  MCPToolUI.swift
//  SwiftMCP
//

import Foundation

/// The page a tool shows its result in, and who can call the tool.
public struct MCPToolUI: Sendable, Equatable, Codable {
    /// A caller that can use a tool.
    public enum Visibility: String, Sendable, Codable {
        /// The AI model.
        case model
        /// A page from the same server.
        case app
    }

    /// The `ui://` address of the page, or nil when the tool shows none.
    public let resourceURI: String?

    /// The callers that can use the tool, or nil for both.
    public let visibility: [Visibility]?

    /// The names of the fields on the wire.
    private enum CodingKeys: String, CodingKey {
        /// The page's address.
        case resourceURI = "resourceUri"
        /// The callers that can use the tool.
        case visibility
    }

    /// Creates the page settings of a tool.
    public init(resourceURI: String? = nil, visibility: [Visibility]? = nil) {
        self.resourceURI = resourceURI
        self.visibility = visibility
    }

    /// Creates page settings from their JSON form, without the callers it doesn't know.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        resourceURI = try container.decodeIfPresent(String.self, forKey: .resourceURI)
        visibility = try container.decodeIfPresent([String].self, forKey: .visibility)?.compactMap(Visibility.init(rawValue:))
    }

    /// A Boolean value indicating whether the AI model can call the tool.
    public var isVisibleToModel: Bool {
        visibility?.contains(.model) ?? true
    }
}
