import Foundation

struct OpenRouterDJScriptService {
    static let defaultModel = "google/gemini-3.8-flash"
    static let fallbackModel = "openai/gpt-5-mini"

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
            maxTokens: 6_000,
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
                maxTokens: 16_000,
                timeout: 180,
                responseFormat: BatchResponseFormat(songCount: songs.count)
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
        // Gemini 3.8 Flash does not advertise frequency_penalty; reject exact
        // repeats so the existing retry can request a distinct full batch.
        var seenScripts = Set<String>()
        var totalLength = 0
        for index in 1..<songCount {
            guard let value = raw[String(index)] else {
                throw OpenRouterError.invalidBatchResponse("Missing transition \(index)")
            }
            let script = sanitizedForSpeech(value)
            guard !script.isEmpty else {
                throw OpenRouterError.invalidBatchResponse("Transition \(index) is empty")
            }
            guard seenScripts.insert(script).inserted else {
                throw OpenRouterError.invalidBatchResponse("Transition \(index) repeats another script")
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
        maxTokens: Int,
        timeout: TimeInterval,
        responseFormat: BatchResponseFormat? = nil
    ) async throws -> String {
        let requestBody = ChatCompletionRequest(
            model: model,
            models: model == Self.fallbackModel ? nil : [Self.fallbackModel],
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
            maxTokens: maxTokens,
            reasoning: .init(effort: "low"),
            responseFormat: responseFormat,
            provider: responseFormat == nil ? nil : .init(requireParameters: true)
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
            if httpResponse.statusCode == 429 {
                throw OpenRouterError.rateLimited
            }
            let providerMessage = (try? JSONDecoder().decode(OpenRouterAPIError.self, from: data))?
                .error.message
            let responseBody = providerMessage ?? String(data: data, encoding: .utf8) ?? "No response body"
            throw OpenRouterError.server(
                statusCode: httpResponse.statusCode,
                message: String(responseBody.prefix(240))
            )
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
    let models: [String]?
    let messages: [ChatMessage]
    let tools: [ServerTool]
    let maxTokens: Int
    let reasoning: Reasoning
    let responseFormat: BatchResponseFormat?
    let provider: Provider?

    struct Reasoning: Encodable {
        let effort: String
    }

    struct Provider: Encodable {
        let requireParameters: Bool

        enum CodingKeys: String, CodingKey {
            case requireParameters = "require_parameters"
        }
    }

    enum CodingKeys: String, CodingKey {
        case model
        case models
        case messages
        case tools
        case maxTokens = "max_tokens"
        case reasoning
        case responseFormat = "response_format"
        case provider
    }
}

private struct OpenRouterAPIError: Decodable {
    let error: Detail

    struct Detail: Decodable {
        let message: String
    }
}

struct BatchResponseFormat: Encodable {
    let type = "json_schema"
    let jsonSchema: JSONSchema

    init(songCount: Int) {
        jsonSchema = JSONSchema(songCount: songCount)
    }

    enum CodingKeys: String, CodingKey {
        case type
        case jsonSchema = "json_schema"
    }

    struct JSONSchema: Encodable {
        let name = "dj_batch_scripts"
        let strict = true
        let schema: ObjectSchema

        init(songCount: Int) {
            schema = ObjectSchema(songCount: songCount)
        }
    }

    struct ObjectSchema: Encodable {
        let type = "object"
        let properties: [String: StringSchema]
        let required: [String]
        let additionalProperties = false

        init(songCount: Int) {
            let keys = (1..<songCount).map(String.init)
            properties = Dictionary(uniqueKeysWithValues: keys.map { ($0, StringSchema()) })
            required = keys
        }

        enum CodingKeys: String, CodingKey {
            case type, properties, required
            case additionalProperties = "additionalProperties"
        }
    }

    struct StringSchema: Encodable {
        let type = "string"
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
    case rateLimited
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
        case .rateLimited:
            "OpenRouter 暂时限流（HTTP 429），请稍后重试。"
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
