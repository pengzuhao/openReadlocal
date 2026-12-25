import Darwin
import Foundation

public enum ShareQueueError: Error, LocalizedError, Sendable, Equatable {
    case unsupportedURLScheme(String)
    case invalidURL(String)
    case unsafeQueuePath(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedURLScheme(let scheme):
            return "Unsupported shared URL scheme: \(scheme). Only http and https are allowed."
        case .invalidURL(let raw):
            return "Invalid shared URL: \(raw)"
        case .unsafeQueuePath(let path):
            return "Refused to access unsafe share queue path: \(path)"
        }
    }
}

public actor ShareQueueStore {
    public static let defaultAppGroupIdentifier = "group.dev.mymacs.readlocal"
    public static let defaultQueueFilename = "share_queue.json"

    public let queueFileURL: URL
    private let lockFileURL: URL

    public init(directoryURL: URL, filename: String = ShareQueueStore.defaultQueueFilename) {
        let safeFilename = FileSecurityUtilities.sanitizeFilename(filename, fallback: Self.defaultQueueFilename)
        self.queueFileURL = directoryURL.appendingPathComponent(safeFilename)
        self.lockFileURL = directoryURL.appendingPathComponent(".\(safeFilename).lock")
    }

    public init(appGroupIdentifier: String = ShareQueueStore.defaultAppGroupIdentifier) {
        let directory: URL
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            directory = container
        } else {
            directory = ArticleStore.defaultStorageDirectory()
        }
        self.queueFileURL = directory.appendingPathComponent(Self.defaultQueueFilename)
        self.lockFileURL = directory.appendingPathComponent(".\(Self.defaultQueueFilename).lock")
    }

    @discardableResult
    public func enqueue(
        url: URL,
        title: String? = nil,
        note: String? = nil,
        tags: [String] = []
    ) throws -> ShareQueueItem {
        try validateSharedURL(url)
        return try withCrossProcessLock {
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
    }

    /// Updates an existing queued item (matched by ID or canonical URL) or inserts a new one,
    /// preserving original ID and timestamp when updating.
    @discardableResult
    public func upsert(
        id: UUID? = nil,
        url: URL,
        title: String? = nil,
        note: String? = nil,
        tags: [String] = []
    ) throws -> ShareQueueItem {
        try validateSharedURL(url)
        return try withCrossProcessLock {
            var items = try loadItems()
            let key = FeedEntry.canonicalURLKey(url)

            if let idx = items.firstIndex(where: { item in
                (id != nil && item.id == id) || FeedEntry.canonicalURLKey(item.url) == key
            }) {
                let existing = items[idx]
                let updated = ShareQueueItem(
                    id: existing.id,
                    url: url,
                    title: title,
                    note: note,
                    tags: tags,
                    sharedAt: existing.sharedAt
                )
                items[idx] = updated
                try persist(items)
                return updated
            }

            let created = ShareQueueItem(url: url, title: title, note: note, tags: tags)
            items.append(created)
            try persist(items)
            return created
        }
    }

    public func pendingItems() throws -> [ShareQueueItem] {
        try withCrossProcessLock {
            try loadItems().sorted { $0.sharedAt < $1.sharedAt }
        }
    }

    public func dequeueAll() throws -> [ShareQueueItem] {
        try withCrossProcessLock {
            let items = try loadItems().sorted { $0.sharedAt < $1.sharedAt }
            if !items.isEmpty {
                try persist([])
            }
            return items
        }
    }

    public func markProcessed(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        try withCrossProcessLock {
            var items = try loadItems()
            items.removeAll { ids.contains($0.id) }
            try persist(items)
        }
    }

    public func remove(id: UUID) throws {
        try markProcessed(ids: [id])
    }

    public func clear() throws {
        try withCrossProcessLock {
            try persist([])
        }
    }

    // MARK: - Private Helpers

    private func validateSharedURL(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty else {
            throw ShareQueueError.unsupportedURLScheme("")
        }
        guard scheme == "http" || scheme == "https" else {
            throw ShareQueueError.unsupportedURLScheme(scheme)
        }
        guard URLSecurityValidator.isSafeHTTPURL(url) else {
            throw ShareQueueError.invalidURL(url.absoluteString)
        }
    }

    private func withCrossProcessLock<T>(_ body: () throws -> T) throws -> T {
        let directory = queueFileURL.deletingLastPathComponent()
        if FileSecurityUtilities.isSymbolicLink(at: directory)
            || FileSecurityUtilities.isSymbolicLink(at: queueFileURL)
            || FileSecurityUtilities.isSymbolicLink(at: lockFileURL) {
            throw ShareQueueError.unsafeQueuePath(queueFileURL.lastPathComponent)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fd = open(lockFileURL.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        if fd < 0 {
            // Fall back to direct execution only if lock file cannot be opened
            return try body()
        }
        defer {
            flock(fd, LOCK_UN)
            close(fd)
        }
        flock(fd, LOCK_EX)
        return try body()
    }

    private func loadItems() throws -> [ShareQueueItem] {
        if FileSecurityUtilities.isSymbolicLink(at: queueFileURL) {
            throw ShareQueueError.unsafeQueuePath(queueFileURL.lastPathComponent)
        }
        guard FileManager.default.fileExists(atPath: queueFileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: queueFileURL)
        guard !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([ShareQueueItem].self, from: data)
        } catch {
            // Quarantine corrupted share queue file so Share Extension & Main App recover cleanly
            _ = FileSecurityUtilities.quarantineCorruptedFile(at: queueFileURL)
            return []
        }
    }

    private func persist(_ items: [ShareQueueItem]) throws {
        let directory = queueFileURL.deletingLastPathComponent()
        if FileSecurityUtilities.isSymbolicLink(at: directory)
            || FileSecurityUtilities.isSymbolicLink(at: queueFileURL) {
            throw ShareQueueError.unsafeQueuePath(queueFileURL.lastPathComponent)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(items)
        #if os(iOS)
        try data.write(to: queueFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: queueFileURL, options: [.atomic])
        #endif
    }
}
