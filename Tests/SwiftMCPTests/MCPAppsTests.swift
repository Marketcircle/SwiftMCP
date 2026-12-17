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

/// A page address that is nil.
private let missingPage: String? = nil

/// A tool that shows its result in a page.
@MCPAppIntentTool(description: "Gets an item", readOnlyHint: true, uiResource: "ui://tests/item")
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private struct GetItemIntent: AppIntent {
    /// The title that gives the tool its name.
    static let title: LocalizedStringResource = "Get Item"

    /// Returns a fixed value.
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: "item")
    }
}

/// A tool that only a page can call.
@MCPAppIntentTool(description: "Shows an item", uiVisibility: [.app])
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private struct ShowItemIntent: AppIntent {
    /// The title that gives the tool its name.
    static let title: LocalizedStringResource = "Show Item"

    /// Returns a fixed value.
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: "shown")
    }
}

/// A tool with nil page settings.
@MCPAppIntentTool(description: "Finds items", uiResource: nil, uiVisibility: nil)
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private struct FindItemsIntent: AppIntent {
    /// The title that gives the tool its name.
    static let title: LocalizedStringResource = "Find Items"

    /// Returns a fixed value.
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: "items")
    }
}

/// A tool whose page address is a nil constant.
@MCPAppIntentTool(description: "Counts items", uiResource: missingPage)
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private struct CountItemsIntent: AppIntent {
    /// The title that gives the tool its name.
    static let title: LocalizedStringResource = "Count Items"

    /// Returns a fixed value.
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: "one")
    }
}

/// A server with one page, one page-only tool, and one plain tool.
@MCPServer(name: "PageServer", version: "1.0")
@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
private final class PageServer: AppShortcutsProvider, MCPAppShortcutsRepresentable, @unchecked Sendable {
    /// The shortcuts the system sees.
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetItemIntent(), phrases: ["Get item in \(.applicationName)"], shortTitle: "Get", systemImageName: "eye")
    }

    /// The tools the server offers.
    static var mcpAppShortcuts: [AppShortcut] {
        [
            AppShortcut(intent: GetItemIntent(), phrases: ["Get item in \(.applicationName)"], shortTitle: "Get", systemImageName: "eye"),
            AppShortcut(intent: ShowItemIntent(), phrases: ["Show item in \(.applicationName)"], shortTitle: "Show", systemImageName: "eye"),
            AppShortcut(intent: FindItemsIntent(), phrases: ["Find items in \(.applicationName)"], shortTitle: "Find", systemImageName: "eye"),
        ]
    }

    /// Creates the server.
    init() {}
}

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension PageServer: MCPResourceProviding {
    /// The empty list of resource templates.
    var mcpResourceTemplates: [MCPResourceTemplate] {
        get async { [] }
    }

    /// Returns the page at the given address.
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

/// Tests how tools, servers, and clients use pages.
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
        #expect(CountItemsIntent.mcpToolMetadata.ui == nil)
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

    @available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
    @Test("The OpenAPI route refuses page-only tools", arguments: [("get-item", 200), ("show-item", 404)])
    func openAPIRoute(tool: String, status: Int) async throws {
        let transport = HTTPSSETransport(server: PageServer(), host: "127.0.0.1", port: 0)
        let uri = "/pageserver/\(tool)"
        let response = try await transport.handleToolCallAsync(request: HTTPRouteRequest(
            method: .POST, uri: uri, path: uri, headers: [], body: Data("{}".utf8), pathParams: [:], queryParams: []
        ))
        #expect(response.status.rawValue == status)
    }

    @Test("A tool list survives page settings it can't read", arguments: [
        ("null", nil),
        ("[]", nil),
        (#"{"ui": "x"}"#, nil),
        (#"{"ui": {"resourceUri": 1}}"#, nil),
        (#"{"ui": {"visibility": ["model", "future"]}}"#, MCPToolUI(visibility: [.model])),
        (#"{"ui": {"visibility": ["future"]}}"#, MCPToolUI(visibility: [])),
    ] as [(String, MCPToolUI?)])
    func unreadableSettings(meta: String, ui: MCPToolUI?) throws {
        let list = #"[{"name": "get-item", "inputSchema": {"type": "object"}, "_meta": \#(meta)}]"#
        let tools = try JSONDecoder().decode([MCPTool].self, from: Data(list.utf8))
        #expect(tools.map(\.name) == ["get-item"])
        #expect(tools.first?.ui == ui)
    }

    @Test("Content that a tool returns keeps its extra information")
    func embeddedContent() throws {
        let uri = try #require(URL(string: itemPage))
        let meta: JSONDictionary = ["ui": ["prefersBorder": true]]
        let content = MCPEmbeddedResource(resource: GenericResourceContent(uri: uri, text: "item", meta: meta))
        let json = try JSONValue(encoding: content)
        #expect(json.dictionaryValue?["resource"]?.dictionaryValue?["_meta"] == .object(meta))
    }

    @Test("A client declares the extensions it sets")
    func clientExtensions() async {
        let proxy = MCPServerProxy(config: .stdio(config: MCPServerStdioConfig(command: "true", args: [], workingDirectory: "/", environment: [:])))
        #expect(await proxy.buildClientCapabilities()["extensions"] == nil)
        await proxy.setExtensions([MCPApps.extensionName: MCPApps.capability])
        #expect(await proxy.buildClientCapabilities()["extensions"] == [.init(MCPApps.extensionName): MCPApps.capability])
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
