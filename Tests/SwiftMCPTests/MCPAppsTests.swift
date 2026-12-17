//
//  MCPAppsTests.swift
//  SwiftMCP
//

import Foundation
import Testing
@testable import SwiftMCP

#if canImport(AppIntents)
import AppIntents

/// The address of the test server's page.
private let itemPage = "ui://tests/item"

/// A tool that shows its result in a page.
@MCPAppIntentTool(description: "Gets an item", readOnlyHint: true, uiResource: "ui://tests/item")
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private struct GetItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Item"

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: "item")
    }
}

/// A tool that only a page can call.
@MCPAppIntentTool(description: "Shows an item", uiVisibility: [.app])
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private struct ShowItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Item"

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: "shown")
    }
}

/// A tool with nil page settings.
@MCPAppIntentTool(description: "Finds items", uiResource: nil, uiVisibility: nil)
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private struct FindItemsIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Items"

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: "items")
    }
}

/// A server with one page, one page-only tool, and one plain tool.
@MCPServer(name: "PageServer", version: "1.0")
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private final class PageServer: AppShortcutsProvider, MCPAppShortcutsRepresentable, @unchecked Sendable {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetItemIntent(), phrases: ["Get item in \(.applicationName)"], shortTitle: "Get", systemImageName: "eye")
    }

    static var mcpAppShortcuts: [AppShortcut] {
        [
            AppShortcut(intent: GetItemIntent(), phrases: ["Get item in \(.applicationName)"], shortTitle: "Get", systemImageName: "eye"),
            AppShortcut(intent: ShowItemIntent(), phrases: ["Show item in \(.applicationName)"], shortTitle: "Show", systemImageName: "eye"),
            AppShortcut(intent: FindItemsIntent(), phrases: ["Find items in \(.applicationName)"], shortTitle: "Find", systemImageName: "eye"),
        ]
    }

    init() {}
}

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension PageServer: MCPResourceProviding {
    var mcpResourceTemplates: [MCPResourceTemplate] {
        get async { [] }
    }

    func getResource(uri: URL) async throws -> [MCPResourceContent] {
        guard uri.absoluteString == itemPage else { return [] }
        return [GenericResourceContent(
            uri: uri,
            mimeType: MCPApps.pageMimeType,
            text: "<!DOCTYPE html>",
            meta: ["ui": ["prefersBorder": true]]
        )]
    }
}

/// The capabilities of a client that can show pages.
private let pageCapabilities: JSONValue = ["extensions": [MCPApps.extensionName: MCPApps.capability]]

/// Connects a client with the given capabilities and returns its results for the requests.
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private func results(
    capabilities: JSONValue,
    requests: [(method: String, params: JSONDictionary)]
) async throws -> [JSONDictionary] {
    let server = PageServer()
    return try await Session(id: UUID()).work { _ in
        var results: [JSONDictionary] = []
        let initialize: (method: String, params: JSONDictionary) = ("initialize", [
            "protocolVersion": "2025-06-18",
            "capabilities": capabilities,
            "clientInfo": ["name": "test", "version": "1.0"],
        ])
        for (index, request) in ([initialize] + requests).enumerated() {
            let message = JSONRPCMessage.request(id: .int(index), method: request.method, params: request.params)
            let reply = await server.handleMessage(message)
            guard case .response(let response) = reply else {
                throw TestError("No result for \(request.method)")
            }
            results.append(response.result ?? [:])
        }
        return results
    }
}

/// Returns the `_meta.ui` object of each listed tool, or null when it has none, keyed by tool name.
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private func listedTools(capabilities: JSONValue) async throws -> [String: JSONValue] {
    let replies = try await results(capabilities: capabilities, requests: [("tools/list", [:])])
    let tools = try #require(replies.last?["tools"]?.arrayValue)
    return Dictionary(uniqueKeysWithValues: tools.compactMap { tool in
        guard let fields = tool.dictionaryValue, let name = fields["name"]?.stringValue else { return nil }
        return (name, fields["_meta"]?.dictionaryValue?["ui"] ?? .null)
    })
}

@Suite("MCP Apps")
struct MCPAppsTests {
    @available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
    @Test("The macro passes page settings into the tool metadata")
    func macroSettings() {
        #expect(GetItemIntent.mcpToolMetadata.ui == MCPToolUI(resourceURI: itemPage))
        #expect(GetItemIntent.mcpToolMetadata.isVisibleToModel)
        #expect(ShowItemIntent.mcpToolMetadata.ui == MCPToolUI(visibility: [.app]))
        #expect(!ShowItemIntent.mcpToolMetadata.isVisibleToModel)
        #expect(FindItemsIntent.mcpToolMetadata.ui == nil)
    }

    @available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
    @Test("A client with page support sees page addresses and page-only tools")
    func listWithSupport() async throws {
        let tools = try await listedTools(capabilities: pageCapabilities)
        #expect(tools == [
            "get-item": ["resourceUri": .string(itemPage)],
            "show-item": ["visibility": ["app"]],
            "find-items": .null,
        ])
    }

    @available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
    @Test("A client without page support sees neither", arguments: [
        [:],
        ["extensions": [:]],
        ["extensions": [.init(MCPApps.extensionName): [:]]],
        ["extensions": [.init(MCPApps.extensionName): ["mimeTypes": ["text/html"]]]],
    ] as [JSONValue])
    func listWithoutSupport(capabilities: JSONValue) async throws {
        let tools = try await listedTools(capabilities: capabilities)
        #expect(tools == ["get-item": .null, "find-items": .null])
    }

    @available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
    @Test("A server with a page declares the extension")
    func serverDeclaresSupport() async throws {
        let reply = try #require(try await results(capabilities: [:], requests: []).first)
        let extensions = reply["capabilities"]?.dictionaryValue?["extensions"]?.dictionaryValue
        #expect(extensions == [MCPApps.extensionName: MCPApps.capability])
    }

    @Test("A server without a page declares no extension")
    func serverWithoutPages() async throws {
        let reply = Calculator().createInitializeResponse(id: .int(1))
        guard case .response(let response) = reply else {
            throw TestError("No initialize result")
        }
        #expect(response.result?["capabilities"]?.dictionaryValue?["extensions"] == nil)
    }

    @available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
    @Test("A page carries its display settings")
    func pageSettings() async throws {
        let replies = try await results(capabilities: pageCapabilities, requests: [("resources/read", ["uri": .string(itemPage)])])
        let page = try #require(replies.last?["contents"]?.arrayValue?.first?.dictionaryValue)
        #expect(page["mimeType"]?.stringValue == MCPApps.pageMimeType)
        #expect(page["text"]?.stringValue == "<!DOCTYPE html>")
        #expect(page["_meta"] == ["ui": ["prefersBorder": true]])
    }

    @available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
    @Test("The OpenAPI spec leaves out page-only tools")
    func openAPI() {
        let spec = OpenAPISpec(server: PageServer(), scheme: "http", host: "localhost:8080")
        #expect(Set(spec.paths.keys) == ["/pageserver/get-item", "/pageserver/find-items"])
    }

    @Test("A tool keeps its page settings through a round trip")
    func toolRoundTrip() throws {
        let ui = MCPToolUI(resourceURI: itemPage, visibility: [.model, .app])
        let tool = MCPTool(name: "get-item", inputSchema: .object(.init(properties: [:], required: [])), ui: ui)
        let decoded = try JSONDecoder().decode(MCPTool.self, from: JSONEncoder().encode(tool))
        #expect(decoded.ui == ui)
    }

    @Test("A renamed tool keeps its page settings")
    func renamedTool() {
        let metadata = MCPToolMetadata(name: "getItem", parameters: [], ui: MCPToolUI(resourceURI: itemPage))
        #expect(metadata.renamed("get-item").ui == metadata.ui)
    }
}
#endif
