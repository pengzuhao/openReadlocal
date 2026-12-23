import CryptoKit
import Foundation

public enum OfflineImageCacheError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL(String)
    case unsupportedURLScheme(String)
    case emptyImageData
    case exceedsSizeLimit(actualBytes: Int, maxBytes: Int)
    case httpError(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid image URL: \(raw)"
        case .unsupportedURLScheme(let scheme):
            return "Unsupported image URL scheme: \(scheme). Only http and https are allowed."
        case .emptyImageData:
            return "Downloaded image data is empty."
        case .exceedsSizeLimit(let actual, let limit):
            return "Image size (\(actual) bytes) exceeds the offline cache limit (\(limit) bytes)."
        case .httpError(let status):
            return "Failed to fetch image (HTTP \(status))."
        }
    }
}

public actor OfflineImageCache {
    public typealias DataFetcher = @Sendable (URL) async throws -> Data

    public static let defaultMaxImageBytes = 10 * 1024 * 1024 // 10 MB per image
    public static let defaultMaxTotalBytes = 100 * 1024 * 1024 // 100 MB total disk cache

    public let cacheDirectory: URL
    public let maxImageBytes: Int
    public let maxTotalBytes: Int
    private let fetcher: DataFetcher

    public init(
        cacheDirectory: URL = OfflineImageCache.defaultCacheDirectory(),
        maxImageBytes: Int = OfflineImageCache.defaultMaxImageBytes,
        maxTotalBytes: Int = OfflineImageCache.defaultMaxTotalBytes,
        fetcher: DataFetcher? = nil
    ) {
        self.cacheDirectory = cacheDirectory
        self.maxImageBytes = max(1, maxImageBytes)
        self.maxTotalBytes = max(max(1, maxImageBytes), maxTotalBytes)
        let perImageLimit = self.maxImageBytes
        self.fetcher = fetcher ?? { url in
            try await Self.defaultFetch(url: url, maxBytes: perImageLimit)
        }
    }

    public static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ReadLocal/OfflineImageCache", isDirectory: true)
    }

    // MARK: - Public API

    /// Validates that a URL uses HTTP or HTTPS and returns its SHA-256 disk cache file path.
    public func cacheFileURL(for url: URL) throws -> URL {
        let normalized = try validateHTTPURL(url)
        let hash = Self.sha256Hex(normalized)
        return cacheDirectory.appendingPathComponent("\(hash).img")
    }

    /// Looks up cached image bytes from disk without triggering a network request.
    public func cachedData(for url: URL) throws -> Data? {
        let fileURL = try cacheFileURL(for: url)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        let data = try Data(contentsOf: fileURL)
        guard !data.isEmpty else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        // Touch modification date for LRU-style eviction ordering
        try? FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: fileURL.path
        )
        return data
    }

    /// Stores image data on disk under the SHA-256 hash of its canonical URL.
    @discardableResult
    public func store(_ data: Data, for url: URL) throws -> URL {
        let fileURL = try cacheFileURL(for: url)
        guard !data.isEmpty else {
            throw OfflineImageCacheError.emptyImageData
        }
        guard data.count <= maxImageBytes else {
            throw OfflineImageCacheError.exceedsSizeLimit(actualBytes: data.count, maxBytes: maxImageBytes)
        }

        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic])
        try pruneIfNeeded(preserving: fileURL)
        return fileURL
    }

    /// Returns cached image bytes if available on disk; otherwise fetches via the injected fetcher,
    /// validates size limits, persists to disk, and returns the bytes.
    public func imageData(for url: URL) async throws -> Data {
        if let cached = try cachedData(for: url) {
            return cached
        }
        _ = try validateHTTPURL(url)
        let downloaded = try await fetcher(url)
        try store(downloaded, for: url)
        return downloaded
    }

    /// Convenience overload accepting a raw URL string.
    public func imageData(forURLString raw: String) async throws -> Data {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            throw OfflineImageCacheError.invalidURL(raw)
        }
        return try await imageData(for: url)
    }

    /// Removes all cached image files from disk.
    public func clear() throws {
        guard FileManager.default.fileExists(atPath: cacheDirectory.path) else {
            return
        }
        let entries = try FileManager.default.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: nil
        )
        for entry in entries {
            try FileManager.default.removeItem(at: entry)
        }
    }

    /// Returns total bytes currently stored in the disk cache directory.
    public func totalCachedBytes() throws -> Int {
        guard FileManager.default.fileExists(atPath: cacheDirectory.path) else {
            return 0
        }
        let entries = try FileManager.default.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        )
        return entries.reduce(into: 0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            sum += size
        }
    }

    // MARK: - Helpers

    private func validateHTTPURL(_ url: URL) throws -> String {
        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty else {
            throw OfflineImageCacheError.unsupportedURLScheme("")
        }
        guard scheme == "http" || scheme == "https" else {
            throw OfflineImageCacheError.unsupportedURLScheme(scheme)
        }
        guard let host = url.host(), !host.isEmpty else {
            throw OfflineImageCacheError.invalidURL(url.absoluteString)
        }
        return FeedEntry.canonicalURLKey(url)
    }

    private func pruneIfNeeded(preserving protectedFile: URL) throws {
        guard FileManager.default.fileExists(atPath: cacheDirectory.path) else { return }
        let entries = try FileManager.default.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        )

        struct CachedEntry {
            let url: URL
            let size: Int
            let modifiedAt: Date
        }

        var items: [CachedEntry] = entries.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return CachedEntry(
                url: url,
                size: values?.fileSize ?? 0,
                modifiedAt: values?.contentModificationDate ?? .distantPast
            )
        }

        var total = items.reduce(0) { $0 + $1.size }
        guard total > maxTotalBytes else { return }

        items.sort { $0.modifiedAt < $1.modifiedAt }
        for item in items where total > maxTotalBytes {
            if item.url.standardizedFileURL == protectedFile.standardizedFileURL {
                continue
            }
            try? FileManager.default.removeItem(at: item.url)
            total -= item.size
        }
    }

    private static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func defaultFetch(url: URL, maxBytes: Int) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OfflineImageCacheError.httpError(http.statusCode)
        }
        guard !data.isEmpty else {
            throw OfflineImageCacheError.emptyImageData
        }
        guard data.count <= maxBytes else {
            throw OfflineImageCacheError.exceedsSizeLimit(actualBytes: data.count, maxBytes: maxBytes)
        }
        return data
    }
}
