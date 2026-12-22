import SwiftUI

enum ReaderFontFamily: String, CaseIterable, Identifiable {
    case serif
    case sans
    case mono

    var id: String { rawValue }

    var label: String {
        switch self {
        case .serif: return "Serif"
        case .sans: return "Sans"
        case .mono: return "Mono"
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .serif: return .serif
        case .sans: return .default
        case .mono: return .monospaced
        }
    }
}

enum ReaderTheme: String, CaseIterable, Identifiable {
    case system
    case sepia
    case midnight

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .sepia: return "Paper"
        case .midnight: return "Midnight"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .system: return Color(.systemBackground)
        case .sepia: return Color(red: 0.97, green: 0.95, blue: 0.90)
        case .midnight: return Color(red: 0.08, green: 0.09, blue: 0.12)
        }
    }

    var foregroundColor: Color {
        switch self {
        case .system: return Color(.label)
        case .sepia: return Color(red: 0.21, green: 0.17, blue: 0.13)
        case .midnight: return Color(red: 0.89, green: 0.91, blue: 0.95)
        }
    }

    var secondaryForegroundColor: Color {
        switch self {
        case .system: return Color(.secondaryLabel)
        case .sepia: return Color(red: 0.45, green: 0.39, blue: 0.33)
        case .midnight: return Color(red: 0.62, green: 0.66, blue: 0.74)
        }
    }

    var cardBackgroundColor: Color {
        switch self {
        case .system: return Color(.secondarySystemBackground)
        case .sepia: return Color(red: 0.93, green: 0.90, blue: 0.84)
        case .midnight: return Color(red: 0.13, green: 0.15, blue: 0.20)
        }
    }
}

@Observable
@MainActor
final class ReaderPreferences {
    var fontFamily: ReaderFontFamily {
        didSet { UserDefaults.standard.set(fontFamily.rawValue, forKey: Keys.fontFamily) }
    }
    var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: Keys.fontSize) }
    }
    var lineSpacing: Double {
        didSet { UserDefaults.standard.set(lineSpacing, forKey: Keys.lineSpacing) }
    }
    var theme: ReaderTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Keys.theme) }
    }
    var showCodeLineNumbers: Bool {
        didSet { UserDefaults.standard.set(showCodeLineNumbers, forKey: Keys.showCodeLineNumbers) }
    }

    private enum Keys {
        static let fontFamily = "readlocal.pref.fontFamily"
        static let fontSize = "readlocal.pref.fontSize"
        static let lineSpacing = "readlocal.pref.lineSpacing"
        static let theme = "readlocal.pref.theme"
        static let showCodeLineNumbers = "readlocal.pref.showCodeLineNumbers"
    }

    init() {
        let defaults = UserDefaults.standard
        self.fontFamily = ReaderFontFamily(rawValue: defaults.string(forKey: Keys.fontFamily) ?? "") ?? .serif
        let storedSize = defaults.double(forKey: Keys.fontSize)
        self.fontSize = storedSize > 0 ? storedSize : 17.5
        let storedSpacing = defaults.object(forKey: Keys.lineSpacing) as? Double
        self.lineSpacing = storedSpacing ?? 7.0
        self.theme = ReaderTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system
        if defaults.object(forKey: Keys.showCodeLineNumbers) == nil {
            self.showCodeLineNumbers = true
        } else {
            self.showCodeLineNumbers = defaults.bool(forKey: Keys.showCodeLineNumbers)
        }
    }

    var bodyFont: Font {
        .system(size: fontSize, weight: .regular, design: fontFamily.fontDesign)
    }

    func headingFont(level: Int) -> Font {
        let multiplier: Double
        switch level {
        case 1: multiplier = 1.55
        case 2: multiplier = 1.32
        case 3: multiplier = 1.16
        default: multiplier = 1.05
        }
        return .system(size: fontSize * multiplier, weight: .bold, design: fontFamily.fontDesign)
    }
}
