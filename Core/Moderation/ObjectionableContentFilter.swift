// Owner: ahi — local objectionable-content filter (App Store guideline 1.2).
//
// The send and receive paths in `ChatViewModel` call `evaluate`. The list is a
// starter lexicon: pass `extraTerms` (or a different `ObjectionableContentFiltering`)
// to extend it. Matching stays on device; nothing here is uploaded.
import Foundation

enum ContentDirection: Equatable, Sendable {
    case outgoing
    case incoming
}

enum ContentFilterAction: Equatable, Sendable {
    case allow
    /// Show the message and mark it so the recipient can report it.
    case flag
    /// Do not send (outgoing) or do not display (incoming).
    case block
}

enum ObjectionableCategory: String, Codable, Hashable, Sendable {
    case harassment
    case sexualContent
    case scam
    case hate
    case other
}

struct ObjectionableTerm: Equatable, Hashable, Codable, Sendable {
    var text: String
    var category: ObjectionableCategory

    init(_ text: String, _ category: ObjectionableCategory) {
        self.text = text
        self.category = category
    }
}

struct ContentFilterVerdict: Equatable, Sendable {
    var action: ContentFilterAction
    var matches: [ObjectionableTerm]

    static let allow = ContentFilterVerdict(action: .allow, matches: [])

    var isBlocked: Bool { action == .block }
    var isFlagged: Bool { action == .flag }
}

struct ContentFilterPolicy: Equatable, Sendable {
    var outgoing: ContentFilterAction = .block
    var incoming: ContentFilterAction = .flag

    static let `default` = ContentFilterPolicy()
}

protocol ObjectionableContentFiltering: Sendable {
    func evaluate(_ text: String, direction: ContentDirection) -> ContentFilterVerdict
}

struct KeywordObjectionableContentFilter: ObjectionableContentFiltering {
    var terms: [ObjectionableTerm]
    var policy: ContentFilterPolicy

    init(
        terms: [ObjectionableTerm] = KeywordObjectionableContentFilter.builtInTerms,
        extraTerms: [ObjectionableTerm] = [],
        policy: ContentFilterPolicy = .default
    ) {
        self.terms = terms + extraTerms
        self.policy = policy
    }

    /// Starter list. Single ASCII words use word boundaries (`porn` does not match `portrait`).
    /// Phrases and non-ASCII terms use case-insensitive substring match.
    /// Kazakh and Arabic entries still need a native-speaker pass.
    static let builtInTerms: [ObjectionableTerm] = [
        ObjectionableTerm("porn", .sexualContent),
        ObjectionableTerm("porno", .sexualContent),
        ObjectionableTerm("pornography", .sexualContent),
        ObjectionableTerm("色情", .sexualContent),
        ObjectionableTerm("порно", .sexualContent),
        ObjectionableTerm("إباحية", .sexualContent),
        ObjectionableTerm("kill yourself", .harassment),
        ObjectionableTerm("去死", .harassment),
        ObjectionableTerm("убей себя", .harassment),
        ObjectionableTerm("seed phrase", .scam),
        ObjectionableTerm("助记词", .scam),
        ObjectionableTerm("验证码发给我", .scam),
        ObjectionableTerm("wire transfer", .scam),
        ObjectionableTerm("heil hitler", .hate),
        ObjectionableTerm("white power", .hate),
    ]

    func evaluate(_ text: String, direction: ContentDirection) -> ContentFilterVerdict {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .allow }

        var matches: [ObjectionableTerm] = []
        var seen = Set<String>()
        for term in terms {
            let key = ObjectionableTextMatching.normalize(term.text)
            guard key.count >= 2, !seen.contains(key) else { continue }
            if ObjectionableTextMatching.contains(term.text, in: trimmed) {
                seen.insert(key)
                matches.append(term)
            }
        }
        guard !matches.isEmpty else { return .allow }

        let action = direction == .outgoing ? policy.outgoing : policy.incoming
        return ContentFilterVerdict(action: action, matches: matches)
    }
}

enum ObjectionableTextMatching {
    static func contains(_ term: String, in text: String) -> Bool {
        let needle = normalize(term)
        let haystack = normalize(text)
        guard needle.count >= 2, !haystack.isEmpty else { return false }
        if isASCIIWord(needle) {
            return matchesWord(needle, in: haystack)
        }
        return haystack.contains(needle)
    }

    static func normalize(_ text: String) -> String {
        let lowered = text.lowercased(with: Locale(identifier: "en_US_POSIX"))
        let parts = lowered.split(whereSeparator: { $0.isWhitespace })
        return parts.joined(separator: " ")
    }

    private static func isASCIIWord(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
        }
    }

    private static func matchesWord(_ word: String, in text: String) -> Bool {
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: word))\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text.contains(word)
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
