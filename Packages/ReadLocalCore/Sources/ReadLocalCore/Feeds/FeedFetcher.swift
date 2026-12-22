import Foundation

public enum NetworkFetchError: Error, LocalizedError, Sendable {
    case invalidHTTPResponse
    case httpStatus(Int)
    case unreadableTextEncoding

    public var errorDescription: String? {
        switch self {
        case .invalidHTTPResponse:
            return "Received an invalid HTTP response."
        case .httpStatus(let code):
            return "Server returned HTTP status \(code)."
        case .unreadableTextEncoding:
            return "Could not decode page text as UTF-8."
        }
    }
}

public struct FeedFetcher: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchData(from url: URL) async throws -> Data {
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
