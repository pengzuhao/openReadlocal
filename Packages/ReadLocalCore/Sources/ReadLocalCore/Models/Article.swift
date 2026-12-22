import Foundation

public enum ReadingStatus: String, Codable, Sendable, CaseIterable, Hashable {
    case inbox
    case archive
}

public struct ExtractedCodeBlock: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var language: String?
    public var code: String

    public init(id: UUID = UUID(), language: String? = nil, code: String) {
        self.id = id
        self.language = language
        self.code = code
    }
}

public struct Article: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var title: String
    public var author: String?
    public var sourceURL: URL?
    public var canonicalURL: URL?
    public var feedID: UUID?
    public var externalGUID: String?
    public var excerpt: String
    public var markdownBody: String
    public var codeBlocks: [ExtractedCodeBlock]
    public var wordCount: Int
    public var readingTimeMinutes: Int
    public var publishedAt: Date?
    public var savedAt: Date
    public var updatedAt: Date
    public var status: ReadingStatus
    public var isFavorite: Bool
    public var readingProgress: Double
    public var tags: [String]
    public var highlights: [Highlight]

    public init(
        id: UUID = UUID(),
        title: String,
        author: String? = nil,
        sourceURL: URL? = nil,
        canonicalURL: URL? = nil,
        feedID: UUID? = nil,
        externalGUID: String? = nil,
        excerpt: String = "",
        markdownBody: String,
        codeBlocks: [ExtractedCodeBlock] = [],
        wordCount: Int = 0,
        readingTimeMinutes: Int = 1,
        publishedAt: Date? = nil,
        savedAt: Date = Date(),
        updatedAt: Date = Date(),
        status: ReadingStatus = .inbox,
        isFavorite: Bool = false,
        readingProgress: Double = 0.0,
        tags: [String] = [],
        highlights: [Highlight] = []
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.sourceURL = sourceURL
        self.canonicalURL = canonicalURL
        self.feedID = feedID
        self.externalGUID = externalGUID
        self.excerpt = excerpt
        self.markdownBody = markdownBody
        self.codeBlocks = codeBlocks
        self.wordCount = wordCount
        self.readingTimeMinutes = max(1, readingTimeMinutes)
        self.publishedAt = publishedAt
        self.savedAt = savedAt
        self.updatedAt = updatedAt
        self.status = status
        self.isFavorite = isFavorite
        self.readingProgress = min(max(readingProgress, 0.0), 1.0)
        self.tags = Self.normalizeTags(tags)
        self.highlights = highlights
    }

    public var effectiveURL: URL? {
        canonicalURL ?? sourceURL
    }

    public var domainHost: String? {
        guard let host = effectiveURL?.host() else { return nil }
        if host.hasPrefix("www.") {
            return String(host.dropFirst(4))
        }
        return host
    }

    public static func normalizeTags(_ rawTags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in rawTags {
            let cleaned = tag
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .lowercased()
            guard !cleaned.isEmpty, !seen.contains(cleaned) else { continue }
            seen.insert(cleaned)
            result.append(cleaned)
        }
        return result
    }
}
