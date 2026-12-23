import Foundation
import Testing
@testable import ReadLocalCore

private actor FetchCounter {
    private(set) var count = 0

    func increment() {
        count += 1
    }
}

@Suite("OfflineImageCache Tests")
struct OfflineImageCacheTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadLocalImageCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Cache miss fetches, persists to SHA-256 hashed file, and hits disk without re-fetching")
    func cacheMissPersistsAndSubsequentHitAvoidsRefetch() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02, 0x03])
        let counter = FetchCounter()
        let url = URL(string: "https://images.example.com/diagram.png")!

        let cache = OfflineImageCache(cacheDirectory: dir) { requestedURL in
            #expect(requestedURL == url)
            await counter.increment()
            return payload
        }

        // Initially absent on disk
        #expect(try await cache.cachedData(for: url) == nil)

        // First fetch -> miss -> invokes fetcher and writes to disk
        let firstData = try await cache.imageData(for: url)
        #expect(firstData == payload)
        #expect(await counter.count == 1)

        // File exists on disk with deterministic SHA-256 hex filename
        let fileURL = try await cache.cacheFileURL(for: url)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        #expect(fileURL.deletingPathExtension().lastPathComponent.count == 64)

        // Second fetch -> hit -> does not invoke fetcher again
        let secondData = try await cache.imageData(for: url)
        #expect(secondData == payload)
        #expect(await counter.count == 1)

        // Separate cache instance pointing to same directory reads from disk directly
        let secondCache = OfflineImageCache(cacheDirectory: dir) { _ in
            Issue.record("Fetcher should not be called when disk cache already has image")
            return Data()
        }
        let persisted = try await secondCache.imageData(for: url)
        #expect(persisted == payload)
    }

    @Test("Rejects non-HTTP/HTTPS URL schemes and invalid URLs")
    func rejectsInvalidAndUnsupportedSchemes() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = OfflineImageCache(cacheDirectory: dir) { _ in
            Issue.record("Fetcher must never be called for invalid schemes")
            return Data([0x01])
        }

        await #expect(throws: OfflineImageCacheError.unsupportedURLScheme("file")) {
            _ = try await cache.imageData(for: URL(string: "file:///etc/passwd")!)
        }

        await #expect(throws: OfflineImageCacheError.unsupportedURLScheme("javascript")) {
            _ = try await cache.imageData(for: URL(string: "javascript:alert(1)")!)
        }

        await #expect(throws: OfflineImageCacheError.unsupportedURLScheme("data")) {
            _ = try await cache.imageData(for: URL(string: "data:image/png;base64,AAAA")!)
        }

        await #expect(throws: OfflineImageCacheError.invalidURL("https:///no-host.png")) {
            _ = try await cache.imageData(for: URL(string: "https:///no-host.png")!)
        }
    }

    @Test("Enforces per-image size limit and clears cached files cleanly")
    func enforcesSizeLimitAndClear() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let limit = 64
        let oversized = Data(repeating: 0xAA, count: 128)
        let small = Data(repeating: 0xBB, count: 32)
        let bigURL = URL(string: "https://cdn.example.com/huge.png")!
        let smallURL = URL(string: "https://cdn.example.com/small.png")!

        let cache = OfflineImageCache(
            cacheDirectory: dir,
            maxImageBytes: limit,
            maxTotalBytes: 256
        ) { url in
            url == bigURL ? oversized : small
        }

        await #expect(throws: OfflineImageCacheError.exceedsSizeLimit(actualBytes: 128, maxBytes: limit)) {
            _ = try await cache.imageData(for: bigURL)
        }
        #expect(try await cache.cachedData(for: bigURL) == nil)

        let stored = try await cache.imageData(for: smallURL)
        #expect(stored == small)
        #expect(try await cache.totalCachedBytes() == 32)

        try await cache.clear()
        #expect(try await cache.cachedData(for: smallURL) == nil)
        #expect(try await cache.totalCachedBytes() == 0)
    }
}
