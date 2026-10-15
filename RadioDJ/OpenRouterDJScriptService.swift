import Foundation

struct OpenRouterDJScriptService {
    static let defaultModel = "openai/gpt-5-mini"

    let apiKey: String
    let model: String
    let systemPrompt: String

    init(
        apiKey: String,
        model: String = Self.defaultModel,
        systemPrompt: String
    ) {
        self.apiKey = apiKey
        self.model = model
        self.systemPrompt = systemPrompt
    }

    func script(currentSong: SongSummary, nextSong: SongSummary) async throws -> String {
        let content = try await completionContent(
            userMessage: DJCommentaryPrompt.pairUserMessage(currentSong: currentSong, nextSong: nextSong),
            maxCompletionTokens: 6_000,
            timeout: 90
        )
        let script = Self.sanitizedForSpeech(content)
        guard !script.isEmpty else {
            throw OpenRouterError.emptyResponse(finishReason: nil)
        }
        return script
    }

    /// Keys 1...(songs.count - 1) identify successive adjacent transitions.
    /// A result is returned only when every requested transition is usable.
    func batchScripts(
        songs: [SongSummary],
        talkativeness: DJTraitLevel
    ) async throws -> [Int: String] {
        guard (2...DJCommentaryPrompt.maxBatchSongCount).contains(songs.count) else {
            throw OpenRouterError.invalidBatchSize
        }

        var lastValidationError: Error?
        for attempt in 0..<2 {
            let retryInstruction = attempt == 0 ? "" : "\n上次输出未通过 JSON 键、内容或总长度校验。请重新生成完整 JSON 对象，确保每个转场都有非空台词，并让所有 value 的总字数符合范围。"
            let content = try await completionContent(
                userMessage: DJCommentaryPrompt.batchUserMessage(songs: songs) + retryInstruction,
                maxCompletionTokens: 16_000,
                timeout: 180
            )
            do {
                return try Self.parseBatchScripts(
                    content,
                    songCount: songs.count,
                    talkativeness: talkativeness
                )
            } catch {
                lastValidationError = error
            }
        }
        throw lastValidationError ?? OpenRouterError.invalidBatchResponse("Unknown validation error")
    }

    static func parseBatchScripts(
        _ content: String,
        songCount: Int,
        talkativeness: DJTraitLevel
    ) throws -> [Int: String] {
        guard (2...DJCommentaryPrompt.maxBatchSongCount).contains(songCount) else {
            throw OpenRouterError.invalidBatchSize
        }
        guard let data = content.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw OpenRouterError.invalidBatchResponse("Response is not a JSON string-to-string dictionary")
        }

        let expectedKeys = Set((1..<songCount).map(String.init))
        guard Set(raw.keys) == expectedKeys else {
            throw OpenRouterError.invalidBatchResponse("Expected exactly keys 1 through \(songCount - 1)")
        }

        let allowedTotalLength = DJCommentaryPrompt.batchCharacterRange(
            songCount: songCount,
            talkativeness: talkativeness
        )
        var result: [Int: String] = [:]
        var totalLength = 0
        for index in 1..<songCount {
            guard let value = raw[String(index)] else {
                throw OpenRouterError.invalidBatchResponse("Missing transition \(index)")
            }
            let script = sanitizedForSpeech(value)
            guard !script.isEmpty else {
                throw OpenRouterError.invalidBatchResponse("Transition \(index) is empty")
            }
            result[index] = script
            totalLength += script.count
        }
        guard allowedTotalLength.contains(totalLength) else {
            throw OpenRouterError.invalidBatchResponse(
                "All transition values must total \(allowedTotalLength.lowerBound)–\(allowedTotalLength.upperBound) characters; received \(totalLength)"
            )
        }
        return result
    }

    private func completionContent(
        userMessage: String,
        maxCompletionTokens: Int,
        timeout: TimeInterval
    ) async throws -> String {
        let requestBody = ChatCompletionRequest(
            model: model,
            messages: [
                ChatMessage(
                    role: "system",
                    content: systemPrompt
                ),
                ChatMessage(
                    role: "user",
                    content: userMessage
                )
            ],
            tools: [
                ServerTool(
                    type: "openrouter:web_search",
                    parameters: .init(engine: "auto", maxResults: 5, maxTotalResults: 8)
                )
            ],
            maxCompletionTokens: maxCompletionTokens,
            reasoning: .init(effort: "low")
        )

        guard let endpoint = URL(string: "https://openrouter.ai/api/v1/chat/completions") else {
            throw OpenRouterError.invalidEndpoint
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Radio DJ", forHTTPHeaderField: "X-Title")
        request.httpBody = try JSONEncoder().encode(requestBody)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw OpenRouterError.invalidResponse
        }

        guard 200..<300 ~= httpResponse.statusCode else {
            let responseBody = String(data: data, encoding: .utf8) ?? "No response body"
            throw OpenRouterError.server(statusCode: httpResponse.statusCode, message: responseBody)
        }

        let completion = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        guard let choice = completion.choices.first else {
            throw OpenRouterError.emptyResponse(finishReason: nil)
        }

        let content = choice.message.content ?? ""
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OpenRouterError.emptyResponse(finishReason: choice.finishReason)
        }
        return content
    }

    private static func sanitizedForSpeech(_ content: String) -> String {
        let patterns = [
            #"\[[^\]]+\]\(https?://[^)]+\)"#,
            #"<https?://[^>]+>"#,
            #"https?://\S+"#,
            #"【[^】]*†[^】]*】"#,
            #"\s*[（(]\s*[,，;；]*\s*[)）]"#
        ]

        let sanitized = patterns.reduce(content) { partialResult, pattern in
            guard let expression = try? NSRegularExpression(pattern: pattern) else {
                return partialResult
            }
            let range = NSRange(partialResult.startIndex..., in: partialResult)
            return expression.stringByReplacingMatches(
                in: partialResult,
                range: range,
                withTemplate: ""
            )
        }

        return sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct ChatCompletionRequest: Encodable {
    let model: String
    let messages: [ChatMessage]
    let tools: [ServerTool]
    let maxCompletionTokens: Int
    let reasoning: Reasoning

    struct Reasoning: Encodable {
        let effort: String
    }

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case tools
        case maxCompletionTokens = "max_completion_tokens"
        case reasoning
    }
}

private struct ChatMessage: Codable {
    let role: String
    let content: String
}

private struct ServerTool: Encodable {
    let type: String
    let parameters: Parameters

    struct Parameters: Encodable {
        let engine: String
        let maxResults: Int
        let maxTotalResults: Int

        enum CodingKeys: String, CodingKey {
            case engine
            case maxResults = "max_results"
            case maxTotalResults = "max_total_results"
        }
    }
}

private struct ChatCompletionResponse: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let message: Message
        let finishReason: String?

        enum CodingKeys: String, CodingKey {
            case message
            case finishReason = "finish_reason"
        }
    }

    struct Message: Decodable {
        let content: String?
    }
}

private enum OpenRouterError: LocalizedError {
    case insufficientSongContext
    case invalidBatchSize
    case invalidBatchResponse(String)
    case invalidEndpoint
    case invalidResponse
    case server(statusCode: Int, message: String)
    case emptyResponse(finishReason: String?)

    var errorDescription: String? {
        switch self {
        case .insufficientSongContext:
            "At least two songs are required to generate DJ commentary."
        case .invalidBatchSize:
            "Batch generation requires 2 to 5 songs."
        case let .invalidBatchResponse(message):
            "Batch script response could not be used: \(message)."
        case .invalidEndpoint:
            "The OpenRouter endpoint is invalid."
        case .invalidResponse:
            "OpenRouter returned an invalid response."
        case let .server(statusCode, message):
            "OpenRouter returned HTTP \(statusCode): \(message)"
        case let .emptyResponse(finishReason):
            if finishReason == "length" {
                "OpenRouter ran out of completion tokens before producing a DJ script."
            } else if let finishReason {
                "OpenRouter returned an empty DJ script (finish reason: \(finishReason))."
            } else {
                "OpenRouter returned an empty DJ script."
            }
        }
    }
}
