import Foundation

/// Generic implementation of MCPResourceContent for simple text resources
public struct GenericResourceContent: MCPResourceContent {
    /// The URI of the resource
    public let uri: URL

    /// The MIME type of the resource
    public let mimeType: String?

    /// The text content, if the resource is text
    public let text: String?

    /// The binary content, if the resource is binary
    public let blob: Data?

    /// The extra information about the content, such as a page's display settings
    public let meta: JSONDictionary?

    /// The names of the fields on the wire.
    private enum CodingKeys: String, CodingKey {
        /// The URI of the resource.
        case uri
        /// The MIME type of the resource.
        case mimeType
        /// The text content.
        case text
        /// The binary content.
        case blob
        /// The extra information about the content.
        case meta = "_meta"
    }

    public init(uri: URL, mimeType: String? = nil, text: String? = nil, blob: Data? = nil, meta: JSONDictionary? = nil) {
        self.uri = uri
        self.mimeType = mimeType
        self.text = text
        self.blob = blob
        self.meta = meta
    }

    /// Converts any resource result to an array of MCPResourceContent
    public static func fromResult(_ result: Any, uri: URL, mimeType: String?) -> [MCPResourceContent] {
        // If already MCPResourceContent
        if let resourceContent = result as? MCPResourceContent {
            return [resourceContent]
        } else if let resourceArray = result as? [MCPResourceContent] {
            return resourceArray
        } else if type(of: result) == Void.self {
            return []
        } else if let str = result as? String {
            return [GenericResourceContent(uri: uri, mimeType: mimeType ?? "text/plain", text: str)]
        } else if let boolVal = result as? Bool {
            return [GenericResourceContent(uri: uri, mimeType: mimeType ?? "text/plain", text: String(boolVal))]
        } else if let intVal = result as? Int {
            return [GenericResourceContent(uri: uri, mimeType: mimeType ?? "text/plain", text: String(intVal))]
        } else if let doubleVal = result as? Double {
            return [GenericResourceContent(uri: uri, mimeType: mimeType ?? "text/plain", text: String(doubleVal))]
        } else if let arr = result as? [Any] {
            let text = String(describing: arr)
            return [GenericResourceContent(uri: uri, mimeType: mimeType ?? "text/plain", text: text)]
        } else if let dict = result as? [String: Any] {
            let text = String(describing: dict)
            return [GenericResourceContent(uri: uri, mimeType: mimeType ?? "text/plain", text: text)]
        } else if let encodable = result as? Encodable {
            let encoder = MCPJSONCoding.makeWireEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let jsonValue = try? JSONValue(encoding: encodable),
               let data = try? encoder.encode(jsonValue),
               let json = String(data: data, encoding: .utf8) {
                return [GenericResourceContent(uri: uri, mimeType: mimeType ?? "application/json", text: json)]
            }
        }
        // Fallback: use String(describing:)
        let text = String(describing: result)
        return [GenericResourceContent(uri: uri, mimeType: mimeType ?? "text/plain", text: text)]
    }
}
