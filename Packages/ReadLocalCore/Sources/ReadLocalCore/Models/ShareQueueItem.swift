import Foundation

public struct ShareQueueItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public let url: URL
    public let title: String?
    public let note: String?
    public let tags: [String]
    public let sharedAt: Date

    public init(
        id: UUID = UUID(),
        url: URL,
        title: String? = nil,
        note: String? = nil,
        tags: [String] = [],
        sharedAt: Date = Date()
    ) {
        self.id = id
        self.url = url
        self.title = title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.note = note?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.tags = Article.normalizeTags(tags)
        self.sharedAt = sharedAt
    }
}
