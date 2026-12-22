import Foundation

public enum HighlightColor: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case yellow
    case green
    case blue
    case pink
    case purple

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .pink: return "Pink"
        case .purple: return "Purple"
        }
    }

    public var obsidianCalloutType: String {
        switch self {
        case .yellow: return "quote"
        case .green: return "tip"
        case .blue: return "info"
        case .pink: return "important"
        case .purple: return "note"
        }
    }
}

public struct Highlight: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var quote: String
    public var note: String?
    public var color: HighlightColor
    public var sectionHeading: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        quote: String,
        note: String? = nil,
        color: HighlightColor = .yellow,
        sectionHeading: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.quote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (trimmedNote?.isEmpty == false) ? trimmedNote : nil
        self.color = color
        let trimmedSection = sectionHeading?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sectionHeading = (trimmedSection?.isEmpty == false) ? trimmedSection : nil
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
