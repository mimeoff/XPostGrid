import Foundation

enum TranslationError: Error {
    case http(Int)
    case unexpected
}

/// Google's web translation endpoint. Returns "" for text that is already Chinese and throws on failure.
func translateToChinese(_ text: String) async throws -> String {
    var request = URLRequest(url: URL(string: "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t")!)
    request.httpMethod = "POST"
    request.timeoutInterval = 10
    request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    request.httpBody = Data("q=\(encoded)".utf8)

    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw TranslationError.http(status) }
    guard let json = try JSONSerialization.jsonObject(with: data) as? [Any] else { throw TranslationError.unexpected }
    if json.count > 2, let language = json[2] as? String, language.lowercased().hasPrefix("zh") { return "" }
    guard let parts = json.first as? [Any] else { throw TranslationError.unexpected }
    let translation = parts.compactMap { ($0 as? [Any])?.first as? String }.joined()
    return translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : translation
}
