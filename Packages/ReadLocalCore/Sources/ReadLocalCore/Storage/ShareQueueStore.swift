import Foundation

public actor ShareQueueStore {
    public static let defaultAppGroupIdentifier = "group.dev.mymacs.readlocal"
    public static let defaultQueueFilename = "share_queue.json"

    public let queueFileURL: URL

    public init(directoryURL: URL, filename: String = ShareQueueStore.defaultQueueFilename) {
        self.queueFileURL = directoryURL.appendingPathComponent(filename)
    }

    public init(appGroupIdentifier: String = ShareQueueStore.defaultAppGroupIdentifier) {
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            self.queueFileURL = container.appendingPathComponent(Self.defaultQueueFilename)
        } else {
            let fallback = ArticleStore.defaultStorageDirectory()
            self.queueFileURL = fallback.appendingPathComponent(Self.defaultQueueFilename)
        }
    }

    @discardableResult
    public func enqueue(
        url: URL,
        title: String? = nil,
        note: String? = nil,
        tags: [String] = []
    ) throws -> ShareQueueItem {
        var items = try loadItems()
        let key = FeedEntry.canonicalURLKey(url)

        if let existing = items.first(where: { FeedEntry.canonicalURLKey($0.url) == key }) {
            return existing
        }

        let item = ShareQueueItem(url: url, title: title, note: note, tags: tags)
        items.append(item)
        try persist(items)
        return item
    }

    public func pendingItems() throws -> [ShareQueueItem] {
        try loadItems().sorted { $0.sharedAt < $1.sharedAt }
    }

    public func dequeueAll() throws -> [ShareQueueItem] {
        let items = try pendingItems()
        if !items.isEmpty {
            try persist([])
        }
        return items
    }

    public func markProcessed(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        var items = try loadItems()
        items.removeAll { ids.contains($0.id) }
        try persist(items)
    }

    public func remove(id: UUID) throws {
        try markProcessed(ids: [id])
    }

    public func clear() throws {
        try persist([])
    }

    private func loadItems() throws -> [ShareQueueItem] {
        guard FileManager.default.fileExists(atPath: queueFileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: queueFileURL)
        guard !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([ShareQueueItem].self, from: data)
    }

    private func persist(_ items: [ShareQueueItem]) throws {
        let directory = queueFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(items)
        try data.write(to: queueFileURL, options: [.atomic])
    }
}
