//
//  MCPApps.swift
//  SwiftMCP
//

import Foundation

/// The MCP Apps extension, which lets a client show a server's page beside a tool result.
public enum MCPApps {
    /// The name that clients and servers declare the extension under.
    public static let extensionName = "io.modelcontextprotocol/ui"

    /// The MIME type of a page.
    public static let pageMimeType = "text/html;profile=mcp-app"

    /// The settings a server or client declares when it supports pages.
    public static let capability: JSONValue = ["mimeTypes": [.string(pageMimeType)]]

    /// Returns a Boolean value indicating whether the declared extensions include page support.
    static func isSupported(in extensions: JSONDictionary?) -> Bool {
        let mimeTypes = extensions?[extensionName]?.dictionaryValue?["mimeTypes"]?.arrayValue ?? []
        return mimeTypes.contains { $0.stringValue == pageMimeType }
    }
}
