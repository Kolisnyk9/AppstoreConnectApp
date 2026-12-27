import Foundation

enum GeminiError: Error, LocalizedError {
    case missingAPIKey
    case invalidResponse
    case apiError(String)
    case rateLimited(retryAfter: String?)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Gemini API key not set. Please add it in Settings."
        case .invalidResponse:
            return "Could not parse the Gemini response."
        case .apiError(let message):
            return message
        case .rateLimited(let retryAfter):
            if let retryAfter {
                return "Rate limit exceeded. Please retry in \(retryAfter)."
            }
            return "Rate limit exceeded. Please wait a moment and try again."
        }
    }
}

enum GeminiService {
    private static let endpoint = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent"

    /// Translates `sourceText` from `sourceLocale` into each of the `targetLocales`.
    /// An optional `customPrompt` lets the user add extra instructions (tone, style, context).
    /// Returns a dictionary mapping locale code -> translated text.
    static func generateTranslations(
        sourceText: String,
        sourceLocale: String,
        targetLocales: [String],
        customPrompt: String = ""
    ) async throws -> [String: String] {
        guard let apiKey = KeychainService.loadGeminiKey(), !apiKey.isEmpty else {
            throw GeminiError.missingAPIKey
        }

        let localeList = targetLocales.joined(separator: ", ")
        let extraInstructions = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "\n\nAdditional instructions from the user:\n\(customPrompt)\n"

        let prompt = """
        You are a professional app store translator specializing in mobile app release notes.

        Your task: Translate the following "What's New" release notes from \(sourceLocale) into each of these locales: \(localeList).
        \(extraInstructions)
        Rules:
        - Keep the same formatting (line breaks, bullet points, emojis) as the source
        - Use natural, native-sounding language for each locale — not literal word-for-word translation
        - Preserve technical terms, brand names, and feature names as-is
        - Keep the tone consistent with the source
        - Each translation must be under 4000 characters

        Return ONLY a valid JSON object where each key is the exact locale code and the value is the translated text. No explanation, no markdown, no code fences — just raw JSON.

        Source text (\(sourceLocale)):
        \(sourceText)
        """

        let requestBody: [String: Any] = [
            "contents": [
                ["parts": [["text": prompt]]]
            ],
            "generationConfig": [
                "temperature": 0.3,
                "responseMimeType": "application/json"
            ]
        ]

        guard var urlComponents = URLComponents(string: endpoint) else {
            throw GeminiError.invalidResponse
        }
        urlComponents.queryItems = [URLQueryItem(name: "key", value: apiKey)]

        guard let url = urlComponents.url else {
            throw GeminiError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

        let (data, response) = try await URLSession.shared.data(for: request)

        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode != 200 {
            throw parseAPIError(data: data, statusCode: httpResponse.statusCode)
        }

        return try parseTranslations(from: data)
    }

    // MARK: - Error Parsing

    private static func parseAPIError(data: Data, statusCode: Int) -> GeminiError {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = json["error"] as? [String: Any] else {
            return .apiError("HTTP \(statusCode): Unknown error")
        }

        let status = error["status"] as? String ?? ""
        let message = error["message"] as? String ?? "Unknown error"

        // Rate limiting
        if statusCode == 429 || status == "RESOURCE_EXHAUSTED" {
            // Try to extract retry delay from message
            let retryAfter = extractRetryDelay(from: message)
            return .rateLimited(retryAfter: retryAfter)
        }

        // Clean up the message — take just the first sentence
        let cleanMessage = cleanErrorMessage(message)
        return .apiError(cleanMessage)
    }

    private static func extractRetryDelay(from message: String) -> String? {
        // Look for "retry in X.XXs" pattern
        guard let range = message.range(of: #"retry in [\d.]+"#, options: .regularExpression) else {
            return nil
        }
        let match = String(message[range])
        // Extract just the number
        let seconds = match.replacingOccurrences(of: "retry in ", with: "")
        if let value = Double(seconds) {
            let rounded = Int(ceil(value))
            return "\(rounded)s"
        }
        return seconds + "s"
    }

    private static func cleanErrorMessage(_ message: String) -> String {
        // Take text up to the first "\n*" (Gemini often appends quota details after this)
        if let range = message.range(of: "\\n*", options: .literal) {
            let trimmed = String(message[message.startIndex..<range.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        // Fallback: first sentence
        if let dotRange = message.range(of: ". ") {
            return String(message[message.startIndex...dotRange.lowerBound])
        }
        return message
    }

    /// Translates `sourceText` and optionally generates promotional text for each target locale.
    /// Returns whatsNew translations and (if requested) promotional text translations.
    static func generateTranslationsAndPromo(
        sourceText: String,
        sourceLocale: String,
        targetLocales: [String],
        includePromotionalText: Bool,
        customPrompt: String = ""
    ) async throws -> (whatsNew: [String: String], promotionalText: [String: String]) {
        guard let apiKey = KeychainService.loadGeminiKey(), !apiKey.isEmpty else {
            throw GeminiError.missingAPIKey
        }

        let localeList = targetLocales.joined(separator: ", ")
        let extraInstructions = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "\n\nAdditional instructions from the user:\n\(customPrompt)\n"

        let promoInstruction = includePromotionalText
            ? """
            - Also generate a short promotional text (max 170 characters) for each locale that summarizes the update in an engaging, marketing-friendly way

            Return ONLY a valid JSON object where each key is the exact locale code and the value is an object with "whatsNew" (the translated release notes) and "promotionalText" (the short promo text). No explanation, no markdown, no code fences — just raw JSON.
            """
            : """

            Return ONLY a valid JSON object where each key is the exact locale code and the value is the translated text. No explanation, no markdown, no code fences — just raw JSON.
            """

        let prompt = """
        You are a professional app store translator specializing in mobile app release notes.

        Your task: Translate the following "What's New" release notes from \(sourceLocale) into each of these locales: \(localeList).
        \(extraInstructions)
        Rules:
        - Keep the same formatting (line breaks, bullet points, emojis) as the source
        - Use natural, native-sounding language for each locale — not literal word-for-word translation
        - Preserve technical terms, brand names, and feature names as-is
        - Keep the tone consistent with the source
        - Each translation must be under 4000 characters
        \(promoInstruction)

        Source text (\(sourceLocale)):
        \(sourceText)
        """

        let requestBody: [String: Any] = [
            "contents": [
                ["parts": [["text": prompt]]]
            ],
            "generationConfig": [
                "temperature": 0.3,
                "responseMimeType": "application/json"
            ]
        ]

        guard var urlComponents = URLComponents(string: endpoint) else {
            throw GeminiError.invalidResponse
        }
        urlComponents.queryItems = [URLQueryItem(name: "key", value: apiKey)]

        guard let url = urlComponents.url else {
            throw GeminiError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

        let (data, response) = try await URLSession.shared.data(for: request)

        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode != 200 {
            throw parseAPIError(data: data, statusCode: httpResponse.statusCode)
        }

        if includePromotionalText {
            return try parseTranslationsWithPromo(from: data)
        } else {
            let whatsNew = try parseTranslations(from: data)
            return (whatsNew: whatsNew, promotionalText: [:])
        }
    }

    // MARK: - Response Parsing

    private static func parseTranslationsWithPromo(from data: Data) throws -> (whatsNew: [String: String], promotionalText: [String: String]) {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let firstCandidate = candidates.first,
              let content = firstCandidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String
        else {
            throw GeminiError.invalidResponse
        }

        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let jsonData = cleaned.data(using: .utf8),
              let dict = try JSONSerialization.jsonObject(with: jsonData) as? [String: [String: String]]
        else {
            throw GeminiError.invalidResponse
        }

        var whatsNew: [String: String] = [:]
        var promo: [String: String] = [:]
        for (locale, fields) in dict {
            if let wn = fields["whatsNew"] { whatsNew[locale] = wn }
            if let pt = fields["promotionalText"] { promo[locale] = pt }
        }
        return (whatsNew: whatsNew, promotionalText: promo)
    }

    private static func parseTranslations(from data: Data) throws -> [String: String] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let firstCandidate = candidates.first,
              let content = firstCandidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String
        else {
            throw GeminiError.invalidResponse
        }

        // Strip markdown code fences if present
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let jsonData = cleaned.data(using: .utf8),
              let translations = try JSONSerialization.jsonObject(with: jsonData) as? [String: String]
        else {
            throw GeminiError.invalidResponse
        }

        return translations
    }
}
