import Foundation

public enum NetworkFetchError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL(String)
    case unsupportedURLScheme(String)
    case blockedHost(String)
    case tooManyRedirects
    case invalidHTTPResponse
    case httpStatus(Int)
    case responseTooLarge(Int)
    case unreadableTextEncoding

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid URL: \(raw)"
        case .unsupportedURLScheme(let scheme):
            return "Unsupported URL scheme: \(scheme). Only http and https are allowed."
        case .blockedHost(let host):
            return "Access to private or local host '\(host)' is blocked."
        case .tooManyRedirects:
            return "Too many HTTP redirects."
        case .invalidHTTPResponse:
            return "Received an invalid HTTP response."
        case .httpStatus(let code):
            return "Server returned HTTP status \(code)."
        case .responseTooLarge(let maxBytes):
            return "Response exceeded maximum allowed size (\(max(1, maxBytes / (1024 * 1024))) MB)."
        case .unreadableTextEncoding:
            return "Could not decode page text as UTF-8."
        }
    }
}

public struct FeedFetcher: Sendable {
    public static let defaultMaxResponseBytes = 15 * 1024 * 1024 // 15 MB

    private let session: URLSession
    private let maxResponseBytes: Int
    private let allowPrivateNetworks: Bool

    public init(
        session: URLSession = .shared,
        maxResponseBytes: Int = FeedFetcher.defaultMaxResponseBytes,
        allowPrivateNetworks: Bool = false
    ) {
        self.session = session
        self.maxResponseBytes = max(1024, maxResponseBytes)
        self.allowPrivateNetworks = allowPrivateNetworks
    }

    public func fetchData(from url: URL) async throws -> Data {
        try validateURL(url)

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("ReadLocal/1.0 (+https://github.com/mymacs/readlocal)", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/rss+xml,application/atom+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")

        let redirectDelegate = SafeRedirectDelegate(allowPrivateNetworks: allowPrivateNetworks)
        let asyncBytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (asyncBytes, response) = try await session.bytes(for: request, delegate: redirectDelegate)
        } catch {
            if let failure = redirectDelegate.recordedFailure {
                throw mapValidationFailure(failure)
            }
            throw error
        }

        if let failure = redirectDelegate.recordedFailure {
            throw mapValidationFailure(failure)
        }

        guard let http = response as? HTTPURLResponse else {
            throw NetworkFetchError.invalidHTTPResponse
        }
        if let finalURL = http.url {
            try validateURL(finalURL)
        }
        guard (200...299).contains(http.statusCode) else {
            throw NetworkFetchError.httpStatus(http.statusCode)
        }
        if http.expectedContentLength > Int64(maxResponseBytes) {
            throw NetworkFetchError.responseTooLarge(maxResponseBytes)
        }

        var data = Data()
        if http.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(http.expectedContentLength), maxResponseBytes))
        }
        for try await byte in asyncBytes {
            if data.count >= maxResponseBytes {
                throw NetworkFetchError.responseTooLarge(maxResponseBytes)
            }
            data.append(byte)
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
        return try FeedParser(maxXMLBytes: maxResponseBytes).parse(data: data, feedURL: url)
    }

    private func validateURL(_ url: URL) throws {
        do {
            _ = try URLSecurityValidator.validateNetworkURL(url, allowPrivateNetworks: allowPrivateNetworks)
        } catch let failure as URLValidationFailure {
            throw mapValidationFailure(failure)
        }
    }

    private func mapValidationFailure(_ failure: URLValidationFailure) -> NetworkFetchError {
        switch failure {
        case .invalidURL(let raw):
            return .invalidURL(raw)
        case .unsupportedScheme(let scheme):
            return .unsupportedURLScheme(scheme.isEmpty ? "(none)" : scheme)
        case .blockedHost(let host):
            return .blockedHost(host)
        case .tooManyRedirects:
            return .tooManyRedirects
        }
    }
}
