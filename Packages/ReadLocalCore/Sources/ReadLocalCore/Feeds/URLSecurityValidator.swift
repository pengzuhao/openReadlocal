import Darwin
import Foundation
import os

internal enum URLValidationFailure: Error, Sendable, Equatable {
    case invalidURL(String)
    case unsupportedScheme(String)
    case blockedHost(String)
    case tooManyRedirects
}

internal enum URLSecurityValidator {
    static func validateNetworkURL(_ url: URL, allowPrivateNetworks: Bool = false) throws -> URL {
        let raw = url.absoluteString
        if raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            throw URLValidationFailure.invalidURL(raw)
        }

        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty else {
            throw URLValidationFailure.unsupportedScheme("")
        }
        guard scheme == "http" || scheme == "https" else {
            throw URLValidationFailure.unsupportedScheme(scheme)
        }
        guard let host = url.host(), !host.isEmpty else {
            throw URLValidationFailure.invalidURL(raw)
        }

        if !allowPrivateNetworks && isPrivateOrRestrictedHost(host) {
            throw URLValidationFailure.blockedHost(host)
        }
        return url
    }

    static func isSafeHTTPURL(_ url: URL) -> Bool {
        let raw = url.absoluteString
        guard !raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else {
            return false
        }
        return true
    }

    static func isPrivateOrRestrictedHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") && host.count >= 2 {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else { return true }

        // Strip IPv6 zone identifier (e.g. fe80::1%en0)
        if let pct = host.firstIndex(of: "%") {
            host = String(host[..<pct])
        }

        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host == "metadata"
            || host == "metadata.google.internal" {
            return true
        }

        // Strict IPv4 literal
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            return isPrivateIPv4(UInt32(bigEndian: ipv4.s_addr))
        }

        // Obfuscated IPv4 literals (decimal integer, hex 0x7f000001, octal 0177.0.0.1, shorthand 127.1)
        if looksLikeNumericIPv4(host) && inet_aton(host, &ipv4) != 0 {
            return isPrivateIPv4(UInt32(bigEndian: ipv4.s_addr))
        }

        // IPv6 literal
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, host, &ipv6) == 1 {
            return isPrivateIPv6(ipv6)
        }

        return false
    }

    private static func looksLikeNumericIPv4(_ host: String) -> Bool {
        // Avoid treating normal domain labels containing non-hex letters as inet_aton candidates
        let segments = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !segments.isEmpty && segments.count <= 4 else { return false }
        for seg in segments {
            guard !seg.isEmpty else { return false }
            if seg.hasPrefix("0x") {
                let hex = seg.dropFirst(2)
                guard !hex.isEmpty, hex.allSatisfy(\.isHexDigit) else { return false }
            } else {
                guard seg.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            }
        }
        return true
    }

    private static func isPrivateIPv4(_ ip: UInt32) -> Bool {
        if (ip & 0xFF00_0000) == 0x0000_0000 { return true } // 0.0.0.0/8 (this network)
        if (ip & 0xFF00_0000) == 0x0A00_0000 { return true } // 10.0.0.0/8 (RFC 1918)
        if (ip & 0xFFC0_0000) == 0x6440_0000 { return true } // 100.64.0.0/10 (CGNAT)
        if (ip & 0xFF00_0000) == 0x7F00_0000 { return true } // 127.0.0.0/8 (loopback)
        if (ip & 0xFFFF_0000) == 0xA9FE_0000 { return true } // 169.254.0.0/16 (link-local / cloud metadata)
        if (ip & 0xFFF0_0000) == 0xAC10_0000 { return true } // 172.16.0.0/12 (RFC 1918)
        if (ip & 0xFFFF_FF00) == 0xC000_0000 { return true } // 192.0.0.0/24 (IETF protocol)
        if (ip & 0xFFFF_0000) == 0xC0A8_0000 { return true } // 192.168.0.0/16 (RFC 1918)
        if (ip & 0xFFFE_0000) == 0xC612_0000 { return true } // 198.18.0.0/15 (benchmarking)
        if (ip & 0xE000_0000) == 0xE000_0000 { return true } // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved
        return false
    }

    private static func isPrivateIPv6(_ addr: in6_addr) -> Bool {
        var copy = addr
        let bytes: [UInt8] = withUnsafeBytes(of: &copy) { Array($0) }
        guard bytes.count == 16 else { return true }

        // :: (unspecified) and ::1 (loopback)
        let prefix15Zero = bytes[0..<15].allSatisfy { $0 == 0 }
        if prefix15Zero && (bytes[15] == 0 || bytes[15] == 1) {
            return true
        }

        // fc00::/7 (Unique Local Address)
        if (bytes[0] & 0xFE) == 0xFC { return true }

        // fe80::/10 (Link-Local)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }

        // ff00::/8 (Multicast)
        if bytes[0] == 0xFF { return true }

        // 100::/64 (Discard-Only)
        if bytes[0] == 0x01 && bytes[1] == 0x00 && bytes[2..<8].allSatisfy({ $0 == 0 }) {
            return true
        }

        // IPv4-mapped ::ffff:a.b.c.d or IPv4-compatible ::a.b.c.d
        let first10Zero = bytes[0..<10].allSatisfy { $0 == 0 }
        let isMapped = first10Zero && bytes[10] == 0xFF && bytes[11] == 0xFF
        let isCompat = first10Zero && bytes[10] == 0x00 && bytes[11] == 0x00
        if isMapped || isCompat {
            let v4 = (UInt32(bytes[12]) << 24)
                | (UInt32(bytes[13]) << 16)
                | (UInt32(bytes[14]) << 8)
                | UInt32(bytes[15])
            return isPrivateIPv4(v4)
        }

        return false
    }
}

internal final class SafeRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private struct State: Sendable {
        var redirectCount: Int = 0
        var failure: URLValidationFailure?
    }

    private let allowPrivateNetworks: Bool
    private let maxRedirects: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(allowPrivateNetworks: Bool = false, maxRedirects: Int = 10) {
        self.allowPrivateNetworks = allowPrivateNetworks
        self.maxRedirects = maxRedirects
    }

    var recordedFailure: URLValidationFailure? {
        state.withLock { $0.failure }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let exceeded = state.withLock { s -> Bool in
            s.redirectCount += 1
            if s.redirectCount > maxRedirects {
                s.failure = .tooManyRedirects
                return true
            }
            return false
        }
        if exceeded {
            completionHandler(nil)
            task.cancel()
            return
        }

        guard let targetURL = request.url else {
            state.withLock { $0.failure = .invalidURL("") }
            completionHandler(nil)
            task.cancel()
            return
        }

        do {
            _ = try URLSecurityValidator.validateNetworkURL(
                targetURL,
                allowPrivateNetworks: allowPrivateNetworks
            )
            completionHandler(request)
        } catch let failure as URLValidationFailure {
            state.withLock { $0.failure = failure }
            completionHandler(nil)
            task.cancel()
        } catch {
            state.withLock { $0.failure = .invalidURL(targetURL.absoluteString) }
            completionHandler(nil)
            task.cancel()
        }
    }
}

internal enum XMLSecurityUtilities {
    /// Detects DTD `<!ENTITY` declarations in the XML prolog (before the root element opens)
    /// without false-positiving on article body text or CDATA sections discussing XML syntax.
    static func containsPrologEntityDeclaration(in data: Data) -> Bool {
        // Inspect up to the first 64 KB (XML prolog / DOCTYPE lives at the start of the document)
        let prefixData = data.prefix(64 * 1024)
        let text = String(data: prefixData, encoding: .utf8)
            ?? String(data: prefixData, encoding: .utf16)
            ?? String(data: prefixData, encoding: .isoLatin1)
            ?? ""
        guard !text.isEmpty else { return false }

        var idx = text.startIndex
        // Skip optional UTF-8 BOM
        if idx < text.endIndex && text[idx] == "\u{FEFF}" {
            idx = text.index(after: idx)
        }

        while idx < text.endIndex {
            while idx < text.endIndex && text[idx].isWhitespace {
                idx = text.index(after: idx)
            }
            guard idx < text.endIndex, text[idx] == "<" else {
                return false
            }

            let remaining = text[idx...]
            if remaining.hasPrefix("<?") {
                guard let close = text.range(of: "?>", range: idx..<text.endIndex) else { return false }
                idx = close.upperBound
                continue
            }
            if remaining.hasPrefix("<!--") {
                guard let close = text.range(of: "-->", range: idx..<text.endIndex) else { return false }
                idx = close.upperBound
                continue
            }
            if remaining.prefix(9).uppercased() == "<!DOCTYPE" {
                // Scan DOCTYPE including optional internal subset `[ ... ]`
                var scan = text.index(idx, offsetBy: 9, limitedBy: text.endIndex) ?? text.endIndex
                var bracketDepth = 0
                var inQuote: Character?
                var doctypeEnd = text.endIndex
                while scan < text.endIndex {
                    let ch = text[scan]
                    if let q = inQuote {
                        if ch == q { inQuote = nil }
                    } else if ch == "\"" || ch == "'" {
                        inQuote = ch
                    } else if ch == "[" {
                        bracketDepth += 1
                    } else if ch == "]" && bracketDepth > 0 {
                        bracketDepth -= 1
                    } else if ch == ">" && bracketDepth == 0 {
                        doctypeEnd = text.index(after: scan)
                        break
                    }
                    scan = text.index(after: scan)
                }
                let doctypeSlice = text[idx..<doctypeEnd].uppercased()
                if doctypeSlice.contains("<!ENTITY") {
                    return true
                }
                idx = doctypeEnd
                continue
            }
            // Reached the root element opening tag (or another non-prolog construct)
            return false
        }
        return false
    }
}

internal enum FileSecurityUtilities {
    static func isSymbolicLink(at url: URL) -> Bool {
        var st = stat()
        let result = url.path.withCString { cPath in
            lstat(cPath, &st)
        }
        guard result == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    static func sanitizeFilename(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0"),
              trimmed != ".",
              trimmed != "..",
              !trimmed.hasPrefix("..") else {
            return fallback
        }
        return trimmed
    }

    static func quarantineCorruptedFile(at fileURL: URL) -> URL? {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              !isSymbolicLink(at: fileURL) else {
            return nil
        }
        let ext = fileURL.pathExtension
        let stem = fileURL.deletingPathExtension().lastPathComponent
        let suffix = UUID().uuidString.prefix(8)
        let backupName = ext.isEmpty
            ? "\(stem).corrupted-\(suffix)"
            : "\(stem).corrupted-\(suffix).\(ext)"
        let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent(backupName)
        do {
            try FileManager.default.moveItem(at: fileURL, to: backupURL)
            return backupURL
        } catch {
            return nil
        }
    }
}
