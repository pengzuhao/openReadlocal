import Foundation

public enum NetworkFetchError: Error, LocalizedError, Sendable {
    case unsupportedURLScheme(String)
    case invalidHTTPResponse
    case httpStatus(Int)
    case responseTooLarge(Int)
    case unreadableTextEncoding

    public var errorDescription: String? {
        switch self {
        case .unsupportedURLScheme(let scheme):
            return "Unsupported URL scheme: \(scheme). Only http and https are allowed."
        case .invalidHTTPResponse:
            return "Received an invalid HTTP response."
        case .httpStatus(let code):
            return "Server returned HTTP status \(code)."
        case .responseTooLarge(let maxBytes):
            return "Response exceeded maximum allowed size (\(maxBytes / (1024 * 1024)) MB)."
        case .unreadableTextEncoding:
            return "Could not decode page text as UTF-8."
        }
    }
}

public struct FeedFetcher: Sendable {
    public static let defaultMaxResponseBytes = 15 * 1024 * 1024 // 15 MB

    private let session: URLSession
    private let maxResponseBytes: Int

    public init(session: URLSession = .shared, maxResponseBytes: Int = FeedFetcher.defaultMaxResponseBytes) {
        self.session = session
        self.maxResponseBytes = max(1024, maxResponseBytes)
    }

    public func fetchData(from url: URL) async throws -> Data {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else {
            throw NetworkFetchError.unsupportedURLScheme(scheme.isEmpty ? "(none)" : scheme)
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("ReadLocal/1.0 (+https://github.com/mymacs/readlocal)", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/rss+xml,application/atom+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NetworkFetchError.invalidHTTPResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw NetworkFetchError.httpStatus(http.statusCode)
        }
        if data.count > maxResponseBytes {
            throw NetworkFetchError.responseTooLarge(maxResponseBytes)
        }
        return data
    }

    public func fetchArticle(from url: URL, tags: [String] = []) async throws -> Article {
        let data = try await fetchData(from: url)
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw NetworkFetchError.unreadableTextEncoding
        }
        let extracted = ArticleExtractor().extract(html: html, baseURL: url)
        return extracted.toArticle(sourceURL: url, tags: tags)
    }

    public func fetchFeed(from url: URL) async throws -> ParsedFeed {
        let data = try await fetchData(from: url)
        return try FeedParser().parse(data: data, feedURL: url)
    }
}
