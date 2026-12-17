import Foundation

/// Reading what a creator's link or code looks like. Nothing here touches the
/// phone, so the tests can run it anywhere.
enum Token {
    /// The name the tap's token travels under, in a link.
    static let name = "blitz_click"

    private static let clickPattern = try! NSRegularExpression(pattern: "(?:^|[?&#])\(name)=([0-9a-fA-F]{20})(?![0-9a-fA-F])")
    private static let codePattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{3,40}$")

    /// The tap's token in a piece of text, usually a copied link. Nil if there is none.
    static func click(in text: String) -> String? {
        // A copied link is short. Anything long is somebody's own clipboard and none of our business.
        guard text.utf16.count <= 2_000 else { return nil }
        let whole = NSRange(text.startIndex..., in: text)
        guard let found = clickPattern.firstMatch(in: text, range: whole), let range = Range(found.range(at: 1), in: text) else { return nil }
        return text[range].lowercased()
    }

    /// A creator's code as somebody typed it, tidied. Nil if it can't be one.
    static func code(_ typed: String) -> String? {
        let tidy = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let whole = NSRange(tidy.startIndex..., in: tidy)
        return codePattern.firstMatch(in: tidy, range: whole) == nil ? nil : tidy
    }

    /// Whether a string is a key from the Blitz dashboard.
    static func isAppKey(_ key: String) -> Bool {
        key.hasPrefix("blitz_app_") && key.count == 58
    }
}
