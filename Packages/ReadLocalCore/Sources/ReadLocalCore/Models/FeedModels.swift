import Foundation

public enum FeedFormat: String, Codable, Sendable, Equatable {
    case rss2
    case atom1
}

public struct FeedEntry: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { deduplicationKey }
    public let guid: String?
    public let title: String
    public let link: URL?
    public let author: String?
    public let publishedAt: Date?
    public let updatedAt: Date?
    public let summary: String?
    public let contentHTML: String?
    public let categories: [String]

    public init(
        guid: String? = nil,
        title: String,
        link: URL? = nil,
        author: String? = nil,
        publishedAt: Date? = nil,
        updatedAt: Date? = nil,
        summary: String? = nil,
        contentHTML: String? = nil,
        categories: [String] = []
    ) {
        self.guid = guid?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.link = link
        self.author = author?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.publishedAt = publishedAt
        self.updatedAt = updatedAt
        self.summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.contentHTML = contentHTML?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.categories = Article.normalizeTags(categories)
    }

    public var effectiveDate: Date? {
        publishedAt ?? updatedAt
    }

    public var deduplicationKey: String {
        if let guid, !guid.isEmpty {
            return "guid:\(guid.lowercased())"
        }
        if let link {
            return "url:\(Self.canonicalURLKey(link))"
        }
        return "title:\(title.lowercased())"
    }

    public static func canonicalURLKey(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return url.absoluteString.lowercased()
        }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        components.fragment = nil
        if components.path.hasSuffix("/") && components.path.count > 1 {
            components.path.removeLast()
        }
        return components.string ?? url.absoluteString.lowercased()
    }
}

public struct ParsedFeed: Codable, Sendable, Equatable {
    public let format: FeedFormat
    public let title: String
    public let subtitle: String?
    public let siteURL: URL?
    public let feedURL: URL?
    public let updatedAt: Date?
    public let entries: [FeedEntry]

    public init(
        format: FeedFormat,
        title: String,
        subtitle: String? = nil,
        siteURL: URL? = nil,
        feedURL: URL? = nil,
        updatedAt: Date? = nil,
        entries: [FeedEntry]
    ) {
        self.format = format
        self.title = title
        self.subtitle = subtitle
        self.siteURL = siteURL
        self.feedURL = feedURL
        self.updatedAt = updatedAt
        self.entries = entries
    }
}

public struct FeedSubscription: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var title: String
    public var feedURL: URL
    public var siteURL: URL?
    public var defaultTags: [String]
    public var addedAt: Date
    public var lastSyncedAt: Date?
    public var lastError: String?

    public init(
        id: UUID = UUID(),
        title: String,
        feedURL: URL,
        siteURL: URL? = nil,
        defaultTags: [String] = [],
        addedAt: Date = Date(),
        lastSyncedAt: Date? = nil,
        lastError: String? = nil
    ) {
        self.id = id
        self.title = title
        self.feedURL = feedURL
        self.siteURL = siteURL
        self.defaultTags = Article.normalizeTags(defaultTags)
        self.addedAt = addedAt
        self.lastSyncedAt = lastSyncedAt
        self.lastError = lastError
    }
}

internal extension String {
    var nonEmptyOrNil: String? {
        isEmpty ? nil : self
    }
}
