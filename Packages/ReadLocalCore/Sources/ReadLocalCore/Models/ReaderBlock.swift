import Foundation

public struct MarkdownTable: Codable, Sendable, Equatable, Hashable {
    public let headers: [String]
    public let rows: [[String]]

    public init(headers: [String], rows: [[String]]) {
        self.headers = headers
        self.rows = rows
    }
}

public enum ReaderBlock: Sendable, Equatable, Hashable, Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case codeBlock(id: Int, language: String?, code: String)
    case blockquote(id: Int, text: String)
    case unorderedList(id: Int, items: [String])
    case orderedList(id: Int, items: [String])
    case table(id: Int, table: MarkdownTable)
    case image(id: Int, url: String, alt: String)
    case divider(id: Int)

    public var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .codeBlock(let id, _, _),
             .blockquote(let id, _),
             .unorderedList(let id, _),
             .orderedList(let id, _),
             .table(let id, _),
             .image(let id, _, _),
             .divider(let id):
            return id
        }
    }

    public var plainText: String {
        switch self {
        case .heading(_, _, let text),
             .paragraph(_, let text),
             .blockquote(_, let text):
            return text
        case .codeBlock(_, _, let code):
            return code
        case .unorderedList(_, let items),
             .orderedList(_, let items):
            return items.joined(separator: "\n")
        case .table(_, let table):
            let headerLine = table.headers.joined(separator: " | ")
            let rowLines = table.rows.map { $0.joined(separator: " | ") }
            return ([headerLine] + rowLines).joined(separator: "\n")
        case .image(_, _, let alt):
            return alt
        case .divider:
            return ""
        }
    }
}
