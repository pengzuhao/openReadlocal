import Foundation
import Testing
@testable import ReadLocalCore

@Suite("ShareQueueStore Tests")
struct ShareQueueStoreTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadLocalShareQueue-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Enqueues, deduplicates URLs, persists across instances, and drains processed items")
    func enqueueDeduplicateAndDrain() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let writer = ShareQueueStore(directoryURL: dir)
        let first = try await writer.enqueue(
            url: URL(string: "https://swift.org/blog/swift-6-released/")!,
            title: "Swift 6 Released",
            note: "Read on flight",
            tags: ["Swift", "Release"]
        )

        // Enqueue same URL without trailing slash -> deduplicated
        let dup = try await writer.enqueue(
            url: URL(string: "https://swift.org/blog/swift-6-released")!,
            title: "Duplicate Share"
        )
        #expect(dup.id == first.id)

        let second = try await writer.enqueue(
            url: URL(string: "https://go.dev/blog/range-over-func")!,
            title: "Range Over Function Types"
        )

        // Read from a separate ShareQueueStore instance (simulating main app reading Share Extension queue)
        let reader = ShareQueueStore(directoryURL: dir)
        let pending = try await reader.pendingItems()
        #expect(pending.count == 2)
        #expect(pending[0].id == first.id)
        #expect(pending[0].tags == ["swift", "release"])
        #expect(pending[1].id == second.id)

        // Mark first item processed
        try await reader.markProcessed(ids: [first.id])
        let remaining = try await reader.pendingItems()
        #expect(remaining.count == 1)
        #expect(remaining[0].id == second.id)

        // Dequeue remaining items
        let drained = try await reader.dequeueAll()
        #expect(drained.count == 1)
        #expect(drained[0].id == second.id)
        #expect(try await reader.pendingItems().isEmpty)
    }
}
