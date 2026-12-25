import Foundation
import os

public enum FeedDateParser {
    private static let rfc822Formats: [String] = [
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "EEE, d MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm Z",
        "EEE, d MMM yyyy HH:mm Z",
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEE, d MMM yyyy HH:mm:ss zzz",
        "EEE, dd MMM yyyy HH:mm zzz",
        "EEE, d MMM yyyy HH:mm zzz",
        "dd MMM yyyy HH:mm:ss Z",
        "d MMM yyyy HH:mm:ss Z",
        "dd MMM yyyy HH:mm:ss zzz",
        "d MMM yyyy HH:mm:ss zzz",
        "EEE, dd MMM yy HH:mm:ss Z",
        "EEE, d MMM yy HH:mm:ss Z",
        "EEE, dd MMM yy HH:mm:ss zzz",
        "EEE, d MMM yy HH:mm:ss zzz"
    ]

    private static let isoFallbackFormats: [String] = [
        "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
        "yyyy-MM-dd'T'HH:mm:ssXXXXX",
        "yyyy-MM-dd'T'HH:mm:ss'Z'",
        "yyyy-MM-dd'T'HH:mmXXXXX",
        "yyyy-MM-dd HH:mm:ss Z",
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd"
    ]

    private static let timezoneReplacements: [(String, String)] = [
        (" UT", " +0000"),
        (" GMT", " +0000"),
        (" UTC", " +0000"),
        (" EST", " -0500"),
        (" EDT", " -0400"),
        (" CST", " -0600"),
        (" CDT", " -0500"),
        (" MST", " -0700"),
        (" MDT", " -0600"),
        (" PST", " -0800"),
        (" PDT", " -0700"),
        (" JST", " +0900"),
        (" CET", " +0100"),
        (" CEST", " +0200")
    ]

    private final class FormatterCache: @unchecked Sendable {
        let isoFractional: ISO8601DateFormatter
        let isoStandard: ISO8601DateFormatter
        let rfc822: [DateFormatter]
        let isoFallback: [DateFormatter]

        init() {
            let frac = ISO8601DateFormatter()
            frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.isoFractional = frac

            let std = ISO8601DateFormatter()
            std.formatOptions = [.withInternetDateTime]
            self.isoStandard = std

            let posixLocale = Locale(identifier: "en_US_POSIX")
            let utcZone = TimeZone(secondsFromGMT: 0)
            self.rfc822 = FeedDateParser.rfc822Formats.map { fmt in
                let df = DateFormatter()
                df.locale = posixLocale
                df.timeZone = utcZone
                df.dateFormat = fmt
                return df
            }
            self.isoFallback = FeedDateParser.isoFallbackFormats.map { fmt in
                let df = DateFormatter()
                df.locale = posixLocale
                df.timeZone = utcZone
                df.dateFormat = fmt
                return df
            }
        }
    }

    private static let cacheLock = OSAllocatedUnfairLock(initialState: FormatterCache())

    public static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized = normalizeNamedTimezone(trimmed)

        return cacheLock.withLock { cache in
            // 1. ISO 8601 with fractional seconds
            if let date = cache.isoFractional.date(from: trimmed) {
                return date
            }

            // 2. Standard ISO 8601
            if let date = cache.isoStandard.date(from: trimmed) {
                return date
            }

            // 3. RFC 822 / 2822
            for formatter in cache.rfc822 {
                if let date = formatter.date(from: normalized) {
                    return date
                }
                if normalized != trimmed, let date = formatter.date(from: trimmed) {
                    return date
                }
            }

            // 4. Additional ISO / date-only fallbacks
            for formatter in cache.isoFallback {
                if let date = formatter.date(from: trimmed) {
                    return date
                }
            }

            return nil
        }
    }

    private static func normalizeNamedTimezone(_ value: String) -> String {
        let upper = value.uppercased()
        for (abbr, offset) in timezoneReplacements {
            if upper.hasSuffix(abbr) {
                return String(value.dropLast(abbr.count)) + offset
            }
        }
        return value
    }
}
