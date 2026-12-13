import Foundation
import NaturalLanguage
import Translation

/// Translates post text into the system's language (see TranslationTarget): Apple's on-device Translation first,
/// Google when Apple cannot. Only English, or Chinese when the target is not Chinese (the languages most posts here
/// come in), offers the system language pack download; other languages use Apple when their pack is already
/// installed and Google otherwise, so the reader is not prompted once per language.
@MainActor
final class PostTranslator {
    enum Outcome {
        case translated(text: String, provider: String)
        /// Already in the target language, or nothing to show.
        case none
        /// The language pack is being offered for download; the page retries when it is ready.
        case waitingForDownload
    }

    let target = TranslationTarget.current
    private let availability = LanguageAvailability()
    private var sessions: [String: TranslationSession] = [:]
    /// Languages Apple cannot handle here, so Google is used for them.
    private var useGoogle: Set<String> = []
    private var offeredDownload: Set<String> = []

    /// Asks the UI to offer the system download for a language pack.
    var requestDownload: ((TranslationSession.Configuration) -> Void)?

    func translate(_ text: String, language: String?) async throws -> Outcome {
        let code = Self.languageCode(language)
        if target.matches(code) { return .none }
        if let code, !useGoogle.contains(code) {
            let source = Locale.Language(identifier: code)
            switch await availability.status(from: source, to: target.language) {
            case .installed:
                let session = sessions[code] ?? TranslationSession(installedSource: source, target: target.language)
                sessions[code] = session
                let response = try await session.translate(text)
                let translated = response.targetText
                return translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? .none : .translated(text: translated, provider: "Apple")
            case .supported where offersDownload(code):
                if !offeredDownload.contains(code) {
                    offeredDownload.insert(code)
                    requestDownload?(TranslationSession.Configuration(source: source, target: target.language))
                }
                return .waitingForDownload
            case .supported:
                break
            case .unsupported:
                useGoogle.insert(code)
            @unknown default:
                useGoogle.insert(code)
            }
        }
        let translated = try await googleTranslate(text, to: target)
        return translated.isEmpty ? .none : .translated(text: translated, provider: "Google")
    }

    /// The download sheet closed: either the pack is installed, or the reader declined and Google takes over.
    func downloadFinished(_ configuration: TranslationSession.Configuration, installed: Bool) async {
        guard let code = configuration.source?.minimalIdentifier else { return }
        let status = await availability.status(from: Locale.Language(identifier: code), to: target.language)
        if !installed || status != .installed { useGoogle.insert(code) }
        sessions[code] = nil
    }

    private func offersDownload(_ code: String) -> Bool {
        if target.matches(code) { return false }
        return code == "en" || code.hasPrefix("en-") || (target.base != "zh" && (code == "zh" || code.hasPrefix("zh-")))
    }

    /// X marks post text with BCP 47 tags such as "en", "ja" or "pt"; "in" is its legacy tag for Indonesian.
    /// The language of a text X gives none for (a bio), as a tag such as "en" or "zh", if it can be told.
    static func recognizedLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.5,
              language != .undetermined else { return nil }
        return Locale.Language(identifier: language.rawValue).languageCode?.identifier
    }

    private static func languageCode(_ language: String?) -> String? {
        guard let language = language?.lowercased(), !language.isEmpty else { return nil }
        if language == "in" { return "id" }
        if language == "iw" { return "he" }
        return language
    }
}
