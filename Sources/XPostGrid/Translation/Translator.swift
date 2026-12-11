import Foundation
import Translation

/// Translates post text into Simplified Chinese: Apple's on-device Translation first, Google when Apple cannot.
/// Only English (most foreign posts) offers the system language pack download; other languages use Apple when
/// their pack is already installed and Google otherwise, so the reader is not prompted once per language.
@MainActor
final class PostTranslator {
    enum Outcome {
        case translated(text: String, provider: String)
        /// Already Chinese, or nothing to show.
        case none
        /// The language pack is being offered for download; the page retries when it is ready.
        case waitingForDownload
    }

    private let target = Locale.Language(identifier: "zh-Hans")
    private let availability = LanguageAvailability()
    private var sessions: [String: TranslationSession] = [:]
    /// Languages Apple cannot handle here, so Google is used for them.
    private var useGoogle: Set<String> = []
    private var offeredDownload: Set<String> = []

    /// Asks the UI to offer the system download for a language pack.
    var requestDownload: ((TranslationSession.Configuration) -> Void)?

    func translate(_ text: String, language: String?) async throws -> Outcome {
        let code = Self.languageCode(language)
        if let code, !useGoogle.contains(code) {
            let source = Locale.Language(identifier: code)
            switch await availability.status(from: source, to: target) {
            case .installed:
                let session = sessions[code] ?? TranslationSession(installedSource: source, target: target)
                sessions[code] = session
                let response = try await session.translate(text)
                let translated = response.targetText
                return translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? .none : .translated(text: translated, provider: "Apple")
            case .supported where Self.offersDownload(code):
                if !offeredDownload.contains(code) {
                    offeredDownload.insert(code)
                    requestDownload?(TranslationSession.Configuration(source: source, target: target))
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
        let translated = try await translateToChinese(text)
        return translated.isEmpty ? .none : .translated(text: translated, provider: "Google")
    }

    /// The download sheet closed: either the pack is installed, or the reader declined and Google takes over.
    func downloadFinished(_ configuration: TranslationSession.Configuration, installed: Bool) async {
        guard let code = configuration.source?.minimalIdentifier else { return }
        let status = await availability.status(from: Locale.Language(identifier: code), to: target)
        if !installed || status != .installed { useGoogle.insert(code) }
        sessions[code] = nil
    }

    private static func offersDownload(_ code: String) -> Bool {
        code == "en" || code.hasPrefix("en-")
    }

    /// X marks post text with BCP 47 tags such as "en", "ja" or "pt"; "in" is its legacy tag for Indonesian.
    private static func languageCode(_ language: String?) -> String? {
        guard let language = language?.lowercased(), !language.isEmpty else { return nil }
        if language == "in" { return "id" }
        if language == "iw" { return "he" }
        return language
    }
}
