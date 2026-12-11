import Foundation

/// The language posts are translated into: the first language in the system's preferred languages
/// (System Settings → General → Language & Region), read when the app starts.
struct TranslationTarget {
    /// A BCP 47 tag for the page script and Apple's Translation, e.g. "zh-Hans", "zh-Hant", "en", "ja".
    let tag: String
    /// The language without script or region, e.g. "zh", "en"; posts already in it are not translated.
    let base: String
    /// The target code Google's endpoint expects, e.g. "zh-CN", "zh-TW", "en".
    let googleCode: String

    var language: Locale.Language { Locale.Language(identifier: tag) }

    static let current = TranslationTarget(preferred: Locale.preferredLanguages.first ?? "zh-Hans")

    init(preferred identifier: String) {
        let language = Locale.Language(identifier: identifier)
        let code = language.languageCode?.identifier ?? "zh"
        base = code
        if code == "zh" {
            // Traditional Chinese when the system says so, or for a region that uses it.
            let traditional = language.script?.identifier == "Hant"
                || (language.script == nil && ["TW", "HK", "MO"].contains(language.region?.identifier ?? ""))
            tag = traditional ? "zh-Hant" : "zh-Hans"
            googleCode = traditional ? "zh-TW" : "zh-CN"
        } else {
            tag = code
            googleCode = code
        }
    }

    /// Whether a language tag (from X or from Google's detection) is the target language already.
    func matches(_ tag: String?) -> Bool {
        guard let tag = tag?.lowercased(), !tag.isEmpty else { return false }
        return tag == base || tag.hasPrefix(base + "-") || tag.hasPrefix(base + "_")
    }
}
