import CryptoKit
import Foundation

public enum OfflineImageCacheError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL(String)
    case unsupportedURLScheme(String)
    case blockedHost(String)
    case unsafeFilePath(String)
    case emptyImageData
    case exceedsSizeLimit(actualBytes: Int, maxBytes: Int)
    case httpError(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid image URL: \(raw)"
        case .unsupportedURLScheme(let scheme):
            return "Unsupported image URL scheme: \(scheme). Only http and https are allowed."
        case .blockedHost(let host):
            return "Blocked private or local image host: \(host)."
        case .unsafeFilePath(let path):
            return "Refused to access unsafe cache path: \(path)"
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
    public let allowPrivateNetworks: Bool
    private let fetcher: DataFetcher

    public init(
        cacheDirectory: URL = OfflineImageCache.defaultCacheDirectory(),
        maxImageBytes: Int = OfflineImageCache.defaultMaxImageBytes,
        maxTotalBytes: Int = OfflineImageCache.defaultMaxTotalBytes,
        allowPrivateNetworks: Bool = false,
        fetcher: DataFetcher? = nil
    ) {
        self.cacheDirectory = cacheDirectory
        self.maxImageBytes = max(1, maxImageBytes)
        self.maxTotalBytes = max(max(1, maxImageBytes), maxTotalBytes)
        self.allowPrivateNetworks = allowPrivateNetworks
        let perImageLimit = self.maxImageBytes
        let allowPrivate = self.allowPrivateNetworks
        self.fetcher = fetcher ?? { url in
            try await Self.defaultFetch(url: url, maxBytes: perImageLimit, allowPrivateNetworks: allowPrivate)
        }
    }

    public static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ReadLocal/OfflineImageCache", isDirectory: true)
    }

    // MARK: - Public API

    /// Validates that a URL uses HTTP or HTTPS (and is not a blocked SSRF host) and returns its SHA-256 disk cache file path.
    public func cacheFileURL(for url: URL) throws -> URL {
        let normalized = try validateHTTPURL(url)
        let hash = Self.sha256Hex(normalized)
        return cacheDirectory.appendingPathComponent("\(hash).img")
    }

    /// Looks up cached image bytes from disk without triggering a network request.
    public func cachedData(for url: URL) throws -> Data? {
        let fileURL = try cacheFileURL(for: url)
        if FileSecurityUtilities.isSymbolicLink(at: fileURL) {
            throw OfflineImageCacheError.unsafeFilePath(fileURL.lastPathComponent)
        }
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
        if FileSecurityUtilities.isSymbolicLink(at: cacheDirectory)
            || FileSecurityUtilities.isSymbolicLink(at: fileURL) {
            throw OfflineImageCacheError.unsafeFilePath(fileURL.lastPathComponent)
        }

        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: [.atomic])
        #endif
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
        guard FileManager.default.fileExists(atPath: cacheDirectory.path),
              !FileSecurityUtilities.isSymbolicLink(at: cacheDirectory) else {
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
        guard FileManager.default.fileExists(atPath: cacheDirectory.path),
              !FileSecurityUtilities.isSymbolicLink(at: cacheDirectory) else {
            return 0
        }
        let entries = try FileManager.default.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey]
        )
        return entries.reduce(into: 0) { sum, url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey])
            guard values?.isSymbolicLink != true else { return }
            sum += values?.fileSize ?? 0
        }
    }

    // MARK: - Helpers

    private func validateHTTPURL(_ url: URL) throws -> String {
        do {
            _ = try URLSecurityValidator.validateNetworkURL(url, allowPrivateNetworks: allowPrivateNetworks)
        } catch let failure as URLValidationFailure {
            switch failure {
            case .invalidURL(let raw):
                throw OfflineImageCacheError.invalidURL(raw)
            case .unsupportedScheme(let scheme):
                throw OfflineImageCacheError.unsupportedURLScheme(scheme)
            case .blockedHost(let host):
                throw OfflineImageCacheError.blockedHost(host)
            case .tooManyRedirects:
                throw OfflineImageCacheError.invalidURL(url.absoluteString)
            }
        }
        return FeedEntry.canonicalURLKey(url)
    }

    private func pruneIfNeeded(preserving protectedFile: URL) throws {
        guard FileManager.default.fileExists(atPath: cacheDirectory.path),
              !FileSecurityUtilities.isSymbolicLink(at: cacheDirectory) else { return }
        let entries = try FileManager.default.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]
        )

        struct CachedEntry {
            let url: URL
            let size: Int
            let modifiedAt: Date
        }

        var items: [CachedEntry] = entries.compactMap { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                return nil
            }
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

    private static func defaultFetch(url: URL, maxBytes: Int, allowPrivateNetworks: Bool) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

        let redirectDelegate = SafeRedirectDelegate(allowPrivateNetworks: allowPrivateNetworks)
        let asyncBytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (asyncBytes, response) = try await URLSession.shared.bytes(for: request, delegate: redirectDelegate)
        } catch {
            if let failure = redirectDelegate.recordedFailure {
                switch failure {
                case .invalidURL(let raw): throw OfflineImageCacheError.invalidURL(raw)
                case .unsupportedScheme(let scheme): throw OfflineImageCacheError.unsupportedURLScheme(scheme)
                case .blockedHost(let host): throw OfflineImageCacheError.blockedHost(host)
                case .tooManyRedirects: throw OfflineImageCacheError.invalidURL(url.absoluteString)
                }
            }
            throw error
        }

        if let failure = redirectDelegate.recordedFailure {
            switch failure {
            case .invalidURL(let raw): throw OfflineImageCacheError.invalidURL(raw)
            case .unsupportedScheme(let scheme): throw OfflineImageCacheError.unsupportedURLScheme(scheme)
            case .blockedHost(let host): throw OfflineImageCacheError.blockedHost(host)
            case .tooManyRedirects: throw OfflineImageCacheError.invalidURL(url.absoluteString)
            }
        }

        if let http = response as? HTTPURLResponse {
            if let finalURL = http.url {
                do {
                    _ = try URLSecurityValidator.validateNetworkURL(finalURL, allowPrivateNetworks: allowPrivateNetworks)
                } catch let failure as URLValidationFailure {
                    switch failure {
                    case .invalidURL(let raw): throw OfflineImageCacheError.invalidURL(raw)
                    case .unsupportedScheme(let scheme): throw OfflineImageCacheError.unsupportedURLScheme(scheme)
                    case .blockedHost(let host): throw OfflineImageCacheError.blockedHost(host)
                    case .tooManyRedirects: throw OfflineImageCacheError.invalidURL(finalURL.absoluteString)
                    }
                }
            }
            if !(200...299).contains(http.statusCode) {
                throw OfflineImageCacheError.httpError(http.statusCode)
            }
            if http.expectedContentLength > Int64(maxBytes) {
                throw OfflineImageCacheError.exceedsSizeLimit(
                    actualBytes: Int(min(http.expectedContentLength, Int64(Int.max))),
                    maxBytes: maxBytes
                )
            }
        }

        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(response.expectedContentLength), maxBytes))
        }
        for try await byte in asyncBytes {
            if data.count >= maxBytes {
                throw OfflineImageCacheError.exceedsSizeLimit(actualBytes: data.count + 1, maxBytes: maxBytes)
            }
            data.append(byte)
        }

        guard !data.isEmpty else {
            throw OfflineImageCacheError.emptyImageData
        }
        return data
    }
}
