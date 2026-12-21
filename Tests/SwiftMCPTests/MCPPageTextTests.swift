//
//  MCPPageTextTests.swift
//  SwiftMCP
//

import Foundation
import Testing
@testable import SwiftMCP

/// The page settings of the tools that show a page.
private let pageSettings = MCPToolUI(resourceURI: "ui://tests/item")

/// The capabilities of a client that can show pages.
private let pageCapabilities: JSONValue = ["extensions": [MCPApps.extensionName: MCPApps.capability]]

/// A result with a short text.
private struct Item: Codable, Sendable, MCPPageTextProviding {
    /// The item's name.
    let name: String
    /// The item's long text.
    var details = "A long text"

    /// The item's name in a sentence, or a blank text when the item has no name.
    var pageText: String { name.isEmpty ? " \n" : "Showed \(name)." }

    /// The names of the item's fields on the wire.
    private enum CodingKeys: String, CodingKey {
        /// The item's name.
        case name
        /// The item's long text.
        case details
    }
}

/// A result without a short text.
private struct PlainItem: Codable, Sendable {
    /// The item's name.
    let name: String
}

/// A result with a short text that doesn't encode to an object.
private struct ItemName: Encodable, Sendable, MCPPageTextProviding {
    /// The text that must never be sent.
    let pageText = "Showed a name."

    /// Encodes the name as a plain string.
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode("Lamp")
    }
}

/// A server whose tools return results with and without a short text.
private struct ItemServer: MCPServer, MCPToolProviding, Sendable {
    /// The server's name.
    let serverName = "ItemServer"
    /// The server's version.
    let serverVersion = "1.0"
    /// The server's missing description.
    let serverDescription: String? = nil

    /// The tools the server offers.
    let mcpToolMetadata = [
        MCPToolMetadata(name: "show-item", parameters: [], returnType: Item.self, isThrowing: true, ui: pageSettings),
        MCPToolMetadata(name: "show-unnamed-item", parameters: [], returnType: Item.self, ui: pageSettings),
        MCPToolMetadata(name: "show-plain-item", parameters: [], returnType: PlainItem.self, ui: pageSettings),
        MCPToolMetadata(name: "show-item-name", parameters: [], returnType: ItemName.self, ui: pageSettings),
        MCPToolMetadata(name: "get-item", parameters: [], returnType: Item.self),
        MCPToolMetadata(name: "refresh-item", parameters: [], returnType: Item.self, ui: MCPToolUI(visibility: [.app])),
    ]

    /// Returns the result of the named tool.
    func callTool(_ name: String, arguments: JSONDictionary) async throws -> Encodable & Sendable {
        if arguments["fail"] != nil { throw TestError("No item") }
        switch name {
        case "show-unnamed-item": return Item(name: "")
        case "show-plain-item": return PlainItem(name: "Lamp")
        case "show-item-name": return ItemName()
        default: return Item(name: "Lamp")
        }
    }
}

/// Connects a client with the given capabilities and returns its result for one tool call.
private func callTool(
    _ name: String,
    arguments: JSONDictionary = [:],
    capabilities: JSONValue = pageCapabilities
) async throws -> JSONDictionary {
    let server = ItemServer()
    return try await Session(id: UUID()).work { _ in
        _ = await server.handleMessage(.request(id: .int(1), method: "initialize", params: [
            "protocolVersion": "2025-06-18",
            "capabilities": capabilities,
            "clientInfo": ["name": "test", "version": "1.0"],
        ]))
        let reply = await server.handleMessage(.request(id: .int(2), method: "tools/call", params: [
            "name": .string(name),
            "arguments": .object(arguments),
        ]))
        guard case .response(let response) = reply else {
            throw TestError("No result for \(name)")
        }
        return response.result ?? [:]
    }
}

/// Returns the only text in a tool result.
private func text(of result: JSONDictionary) throws -> String {
    let content = try #require(result["content"]?.arrayValue)
    #expect(content.count == 1)
    return try #require(content.first?.dictionaryValue?["text"]?.stringValue)
}

/// Returns the JSON that a tool result has as text.
private func decodedText(of result: JSONDictionary) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: Data(text(of: result).utf8))
}

/// Tests when a result's short text takes the place of the whole result.
@Suite("Short text beside a page")
struct MCPPageTextTests {
    /// The whole item on the wire.
    private let item: JSONValue = ["name": "Lamp", "details": "A long text"]

    @Test("A client with page support gets the short text and the whole result as data")
    func shortText() async throws {
        let result = try await callTool("show-item")
        #expect(try text(of: result) == "Showed Lamp.")
        #expect(result["structuredContent"] == item)
        #expect(result["isError"] == false)
    }

    @Test("A client without page support gets the whole result as text", arguments: [
        [:],
        ["extensions": [.init(MCPApps.extensionName): ["mimeTypes": ["text/html"]]]],
    ] as [JSONValue])
    func withoutSupport(capabilities: JSONValue) async throws {
        let result = try await callTool("show-item", capabilities: capabilities)
        #expect(try decodedText(of: result) == item)
        #expect(result["structuredContent"] == item)
    }

    @Test("A tool without a page returns the whole result as text", arguments: ["get-item", "refresh-item"])
    func withoutPage(tool: String) async throws {
        let result = try await callTool(tool)
        #expect(try decodedText(of: result) == item)
        #expect(result["structuredContent"] == item)
    }

    @Test("A result without a short text is whole as text")
    func withoutShortText() async throws {
        let result = try await callTool("show-plain-item")
        #expect(try decodedText(of: result) == ["name": "Lamp"])
    }

    @Test("A blank short text is never sent")
    func blankShortText() async throws {
        let result = try await callTool("show-unnamed-item")
        #expect(try decodedText(of: result) == ["name": "", "details": "A long text"])
    }

    @Test("A result that isn't an object keeps its text")
    func withoutStructuredContent() async throws {
        let result = try await callTool("show-item-name")
        #expect(try text(of: result) == "Lamp")
        #expect(result["structuredContent"] == nil)
    }

    @Test("A failed call returns its error as text")
    func failedCall() async throws {
        let result = try await callTool("show-item", arguments: ["fail": true])
        #expect(result["isError"] == true)
        #expect(try !text(of: result).contains("Showed"))
        #expect(result["structuredContent"] == nil)
    }
}
