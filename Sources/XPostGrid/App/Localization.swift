import Foundation

/// The interface follows the system language: Chinese when the first preferred language
/// (System Settings → General → Language & Region) is Chinese, English otherwise. Read when the app starts.
enum UILanguage {
    static let isChinese = (Locale.preferredLanguages.first ?? "zh").lowercased().hasPrefix("zh")
    /// Passed to the page script, which shows its few texts in the same language.
    static let code = isChinese ? "zh" : "en"
}

/// The Chinese or English text for the interface, by the system language.
func L(_ chinese: String, _ english: String) -> String {
    UILanguage.isChinese ? chinese : english
}
