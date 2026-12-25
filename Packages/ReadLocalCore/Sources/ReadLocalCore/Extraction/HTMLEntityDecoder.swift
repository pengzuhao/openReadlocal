import Foundation

public enum HTMLEntityDecoder {
    private static let namedEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": " ",
        "ensp": " ",
        "emsp": " ",
        "thinsp": " ",
        "ndash": "\u{2013}",
        "mdash": "\u{2014}",
        "lsquo": "\u{2018}",
        "rsquo": "\u{2019}",
        "ldquo": "\u{201C}",
        "rdquo": "\u{201D}",
        "hellip": "\u{2026}",
        "copy": "\u{00A9}",
        "reg": "\u{00AE}",
        "trade": "\u{2122}",
        "bull": "\u{2022}",
        "middot": "\u{00B7}",
        "times": "\u{00D7}",
        "divide": "\u{00F7}",
        "laquo": "\u{00AB}",
        "raquo": "\u{00BB}",
        "larr": "\u{2190}",
        "rarr": "\u{2192}",
        "uarr": "\u{2191}",
        "darr": "\u{2193}",
        "deg": "\u{00B0}",
        "plusmn": "\u{00B1}",
        "euro": "\u{20AC}",
        "pound": "\u{00A3}",
        "yen": "\u{00A5}",
        "cent": "\u{00A2}",
        "sect": "\u{00A7}"
    ]

    public static func decode(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var output = ""
        output.reserveCapacity(input.count)

        var index = input.startIndex
        while index < input.endIndex {
            if input[index] == "&" {
                let entityStart = input.index(after: index)
                let searchEnd = input.index(entityStart, offsetBy: 13, limitedBy: input.endIndex) ?? input.endIndex
                if let semicolon = input[entityStart..<searchEnd].firstIndex(of: ";") {
                    let distance = input.distance(from: entityStart, to: semicolon)
                    if distance > 0 && distance <= 12 {
                        let entity = String(input[entityStart..<semicolon])
                        if let decoded = decodeEntity(entity) {
                            output.append(decoded)
                            index = input.index(after: semicolon)
                            continue
                        }
                    }
                }
            }
            output.append(input[index])
            index = input.index(after: index)
        }
        return output
    }

    private static func decodeEntity(_ entity: String) -> String? {
        if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
            let hex = entity.dropFirst(2)
            if let scalarValue = UInt32(hex, radix: 16) {
                return sanitizeNumericScalar(scalarValue)
            }
            return nil
        }
        if entity.hasPrefix("#") {
            let dec = entity.dropFirst(1)
            if let scalarValue = UInt32(dec, radix: 10) {
                return sanitizeNumericScalar(scalarValue)
            }
            return nil
        }
        return namedEntities[entity] ?? namedEntities[entity.lowercased()]
    }

    private static func sanitizeNumericScalar(_ value: UInt32) -> String? {
        // HTML5 §13.2.5.73: NUL becomes U+FFFD; strip non-whitespace C0 control characters
        if value == 0 {
            return "\u{FFFD}"
        }
        if value < 0x20 && value != 0x09 && value != 0x0A && value != 0x0D {
            return nil
        }
        if value == 0x7F {
            return nil
        }
        guard let scalar = UnicodeScalar(value) else { return nil }
        return String(scalar)
    }
}
