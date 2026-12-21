//
//  MCPPageTextProviding.swift
//  SwiftMCP
//

/// A tool result that has a short text for the AI model.
///
/// SwiftMCP sends the short text when the tool has a page, the client can show pages, and the
/// result is an object. The page gets the whole result as structured content. Every other client
/// gets the whole result as text.
public protocol MCPPageTextProviding: Sendable {
    /// The text that the model gets in place of the whole result.
    var pageText: String { get }
}
