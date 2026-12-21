# Tools

Learn how to expose functions as MCP tools using the ``MCPTool`` macro.

## Overview

Tools are the primary way to call functionality on a SwiftMCP server. By decorating a
function with ``MCPTool`` the macro generates the metadata needed for JSON-RPC and
OpenAPI integration. Documentation comments become the tool description and parameter
information automatically.

```swift
@MCPServer
actor ExampleServer {
    /// Adds two numbers
    /// - Parameters:
    ///   - a: First number
    ///   - b: Second number
    /// - Returns: The sum
    @MCPTool
    func add(a: Int, b: Int) -> Int {
        a + b
    }
}
```

Each ``MCPTool`` can be marked as consequential or not using the `isConsequential`
parameter. This value is exported in the OpenAPI schema and allows clients to decide if
calling the tool has side effects. A set read-only hint or a true destructive hint
overrides it.

### Pages

With the MCP Apps extension, a client can show a tool's result in a page from your server.
Give an `MCPAppIntentTool` the page's `ui://` address:

```swift
@MCPAppIntentTool(description: "Gets an item", uiResource: "ui://example/item")
struct GetItemIntent: AppIntent { ... }
```

Serve the page from `getResource(uri:)` with the MIME type ``MCPApps/pageMimeType``. Put
its display settings in the `meta` of ``GenericResourceContent``.

A tool with `uiVisibility: [.app]` is meant for pages only. The client hides it from the AI
model and refuses the model's calls. SwiftMCP itself doesn't refuse them, so never use this
setting as a security check. The tool isn't available through OpenAPI.

A client that can't show pages gets a tool list without page addresses and without
page-only tools. The tool's text result must make sense on its own.

The model gets the text of a result, and the page gets the structured content. By default,
both hold the whole result. To keep the model's copy short, conform the result to
``MCPPageTextProviding``:

```swift
extension Item: MCPPageTextProviding {
    var pageText: String { "Showed the user the item “\(name)”." }
}
```

SwiftMCP sends the short text only when the tool has a page, the client can show pages, and
the result encodes to an object. In every other case, the text holds the whole result.

### Completions

Parameter completion values can be provided by conforming your server to
``MCPCompletionProviding``. If no custom completions are supplied, SwiftMCP provides
default suggestions for ``Bool`` parameters and any ``CaseIterable`` enum.
