import Foundation

enum DJCollectionKind: Equatable {
    case playlist, album
}

struct DJCollectionContext: Equatable {
    let kind: DJCollectionKind
    let title: String
    let theme: String
    let facts: [String]
    let sourceDescription: String?
    let isAppleEditorial: Bool

    var pointOfThemeInformation: String {
        switch kind {
        case .playlist:
            let details = [title, theme, sourceDescription]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return details.joined(separator: "；")
        case .album:
            let details = ([title, theme] + facts)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return "album介绍：" + details.joined(separator: "；")
        }
    }
}

struct DJCollectionAnalysisReport {
    let context: DJCollectionContext?
    let model: String
    let httpStatus: Int
    let finishReason: String?
    let rawResponse: String
    let usable: Bool?
    let confidence: Double?
    let sourceURLs: [String]
    let decision: String
}

struct DJArtistResearchContext {
    let artist: String
    let isComposer: Bool
    let biography: String
    let sourceURLs: [String]

    func information(songPosition: String) -> String {
        "\(biography)"
    }
}

struct DJArtistResearchReport {
    let context: DJArtistResearchContext?
    let model: String
    let httpStatus: Int
    let finishReason: String?
    let rawResponse: String
    let decision: String
}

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

    func script(userPrompt: String) async throws -> String {
        let content = try await completionContent(
            userMessage: userPrompt,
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
        talkativeness: DJTraitLevel,
        expandedLength: Bool = false,
        userPrompt: String,
        onAttempt: (@MainActor (String) -> Void)? = nil
    ) async throws -> [Int: String] {
        guard (2...DJCommentaryPrompt.maxBatchSongCount).contains(songs.count) else {
            throw OpenRouterError.invalidBatchSize
        }

        var lastValidationError: Error?
        for attempt in 0..<2 {
            let retryInstruction = attempt == 0 ? "" : "\n上次输出未通过 JSON 键、内容或总长度校验。请重新生成完整 JSON 对象，确保每个转场都有非空台词，并让所有 value 的总字数符合范围。"
            let attemptedUserPrompt = userPrompt + retryInstruction
            if let onAttempt {
                await onAttempt(attemptedUserPrompt)
            }
            let content = try await completionContent(
                userMessage: attemptedUserPrompt,
                maxTokens: 16_000,
                timeout: 180,
                responseFormat: .batch(BatchResponseFormat(songCount: songs.count))
            )
            do {
                return try Self.parseBatchScripts(
                    content,
                    songCount: songs.count,
                    talkativeness: talkativeness,
                    expandedLength: expandedLength
                )
            } catch {
                lastValidationError = error
            }
        }
        throw lastValidationError ?? OpenRouterError.invalidBatchResponse("Unknown validation error")
    }

    func analyzeCollection(
        collection: PlaylistSummary,
        songs: [SongSummary],
        kind: DJCollectionKind,
        playlistDescription: String? = nil
    ) async throws -> DJCollectionAnalysisReport {
        let completion = try await completionResult(
            userMessage: Self.collectionAnalysisUserMessage(
                collection: collection, songs: songs, kind: kind,
                playlistDescription: playlistDescription
            ),
            maxTokens: kind == .album ? 2_000 : 1_000,
            timeout: kind == .album ? 90 : 60,
            responseFormat: .collection(CollectionResponseFormat()),
            includeWebSearch: kind == .album
        )
        let content = completion.content
        guard let data = content.data(using: .utf8),
              let result = try? JSONDecoder().decode(CollectionAnalysisResult.self, from: data) else {
            return DJCollectionAnalysisReport(
                context: nil, model: completion.model, httpStatus: completion.httpStatus,
                finishReason: completion.finishReason, rawResponse: content,
                usable: nil, confidence: nil, sourceURLs: [], decision: "API 已返回，但内容不是预期的 JSON"
            )
        }
        let theme = result.theme.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasValidSource = result.sourceURLs.contains(where: {
            guard let url = URLComponents(string: $0) else { return false }
            return url.scheme == "https" && url.host != nil
        })
        let accepted = result.usable
            && result.confidence.isFinite
            && result.confidence <= 1
            && result.confidence >= (kind == .playlist ? 0.7 : 0.65)
            && !theme.isEmpty
            && (kind == .playlist || hasValidSource)
        let decision: String
        if !result.usable {
            decision = "模型判断主题或资料不足"
        } else if result.confidence < (kind == .playlist ? 0.7 : 0.65) {
            decision = "可信度低于采用门槛"
        } else if theme.isEmpty {
            decision = "返回的主题为空"
        } else if kind == .album && !hasValidSource {
            decision = "专辑资料缺少有效的 HTTPS 来源"
        } else {
            decision = "已采用主题：\(theme)"
        }
        let context = accepted ? DJCollectionContext(
            kind: kind, title: collection.name, theme: String(theme.prefix(240)),
            facts: kind == .album
                ? Array(result.facts.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)) }
                    .filter { !$0.isEmpty }.prefix(4)) : [],
            sourceDescription: kind == .playlist ? playlistDescription : nil,
            isAppleEditorial: kind == .playlist && collection.isAppleEditorial
        ) : nil
        return DJCollectionAnalysisReport(
            context: context, model: completion.model, httpStatus: completion.httpStatus,
            finishReason: completion.finishReason, rawResponse: content,
            usable: result.usable, confidence: result.confidence,
            sourceURLs: result.sourceURLs, decision: decision
        )
    }

    func researchArtist(artist: String, isComposer: Bool = false) async throws -> DJArtistResearchReport {
        let role = isComposer ? "作曲家" : "音乐人"
        let completion = try await completionResult(
            userMessage: """
            请联网查找\(role)「\(artist)」的可靠简介，优先参考 Wikipedia、Apple Music 艺人简介及官方资料。核实身份后，用中文写一段约 200–400 字的 biography，概括生涯、音乐风格和重要经历；用数句简短、可独立引用的事实组成自然段。\(isComposer ? "请聚焦作曲家本人，区分作曲与演奏、指挥。" : "")不要猜测创作意图，也不要把网址或引用标记写进 biography。来源网址只放在 sourceURLs。若身份或资料无法核实，usable=false。只输出符合 schema 的 JSON。
            """,
            maxTokens: 3_000,
            timeout: 90,
            responseFormat: .artist(ArtistResearchResponseFormat()),
            includeWebSearch: true
        )
        func report(context: DJArtistResearchContext?, decision: String) -> DJArtistResearchReport {
            DJArtistResearchReport(
                context: context, model: completion.model, httpStatus: completion.httpStatus,
                finishReason: completion.finishReason, rawResponse: completion.content, decision: decision
            )
        }
        guard let data = completion.content.data(using: .utf8),
              let result = try? JSONDecoder().decode(ArtistResearchResult.self, from: data) else {
            return report(context: nil, decision: "返回内容不是预期的 JSON")
        }
        guard result.usable,
              result.sourceURLs.contains(where: { URLComponents(string: $0)?.scheme == "https" && URLComponents(string: $0)?.host != nil }) else {
            return report(context: nil, decision: "资料未达到可采用条件")
        }
        let biography = result.biography.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !biography.isEmpty else {
            return report(context: nil, decision: "缺少音乐人简介")
        }
        let context = DJArtistResearchContext(
            artist: artist, isComposer: isComposer, biography: biography,
            sourceURLs: result.sourceURLs.filter { URLComponents(string: $0)?.scheme == "https" }
        )
        return report(context: context, decision: "已缓存音乐人简介")
    }

    static func collectionAnalysisUserMessage(
        collection: PlaylistSummary,
        songs: [SongSummary],
        kind: DJCollectionKind,
        playlistDescription: String? = nil
    ) -> String {
        let songList = songs.enumerated().map { index, song in
            "\(index + 1). \(song.title) | artist: \(song.artist) | composer: \(song.composer ?? "未提供") | genres: \(song.genres.joined(separator: "、")) | \(song.album) | \(Int(song.duration.rounded())) 秒"
        }.joined(separator: "\n")
        let instruction: String
        switch kind {
        case .playlist:
            instruction = playlistDescription == nil
                ? """
                根据播放列表名称和全部曲目，判断是否有大概率贯穿全列表的音乐风格或主题。只有明确且有曲目证据时 usable=true，confidence 至少为 0.7。普通的混合歌单、仅凭名字猜测、或只适用于少数曲目的标签都应返回 usable=false。theme 用一句简短中文描述可供 DJ 点题的风格或主题；facts 和 sourceURLs 必须为空数组。不要搜索网页。
                """
                : """
                请把提供的播放列表说明视为判断策展主题的重要第一手资料，并结合全部曲目检查是否相符。特别是 Apple Music 官方说明，它可直接说明策展意图；跨风格选曲也可能由同一情境或故事串联。只有说明有清晰主题且与曲目不明显冲突时 usable=true，confidence 至少为 0.7。不要把列表的策展意图误写成歌曲作者的创作意图。theme 用一句简短中文概括说明中确有依据的主题；facts 和 sourceURLs 必须为空数组。不要搜索网页。
                """
        case .album:
            instruction = """
            使用网页搜索核实这张专辑的主题、创作背景、创作意图或相关故事。用专辑名、艺人和曲目交叉核对，避免同名专辑混淆。仅在找到可靠来源时 usable=true，并在 sourceURLs 中列出实际查到的来源 URL；否则返回 usable=false。theme 用一句简短中文概括，facts 最多 4 条，只写有来源支持的事实。不确定的艺术家意图或主观解读不能写成事实。
            """
        }
        let descriptionBlock = playlistDescription.map { description in
            if kind == .album {
                return "\nApple Music 专辑介绍：\n\(description)\n"
            }
            return "\n\(collection.isAppleEditorial ? "Apple Music 官方策展说明" : "播放列表说明")（\(collection.curatorName ?? "未注明策展人")）：\n\(description)\n"
        } ?? ""
        return "合集名称：\(collection.name)\n类型：\(kind == .album ? "album" : "playlist")\(descriptionBlock)\n全部曲目：\n\(songList)\n\n\(instruction)\n只输出符合 schema 的 JSON。"
    }

    static func parseBatchScripts(
        _ content: String,
        songCount: Int,
        talkativeness: DJTraitLevel,
        expandedLength: Bool = false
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
            talkativeness: talkativeness,
            expandedLength: expandedLength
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
        responseFormat: CompletionResponseFormat? = nil,
        includeWebSearch: Bool = true
    ) async throws -> String {
        try await completionResult(
            userMessage: userMessage, maxTokens: maxTokens, timeout: timeout,
            responseFormat: responseFormat, includeWebSearch: includeWebSearch
        ).content
    }

    private func completionResult(
        userMessage: String,
        maxTokens: Int,
        timeout: TimeInterval,
        responseFormat: CompletionResponseFormat? = nil,
        includeWebSearch: Bool = true
    ) async throws -> DJCompletionResult {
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
            tools: includeWebSearch ? [
                ServerTool(
                    type: "openrouter:web_search",
                    parameters: .init(engine: "auto", maxResults: 5, maxTotalResults: 8)
                )
            ] : [],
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
        return DJCompletionResult(
            content: content,
            model: completion.model ?? model,
            httpStatus: httpResponse.statusCode,
            finishReason: choice.finishReason
        )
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

private struct DJCompletionResult {
    let content: String
    let model: String
    let httpStatus: Int
    let finishReason: String?
}

private struct ChatCompletionRequest: Encodable {
    let model: String
    let models: [String]?
    let messages: [ChatMessage]
    let tools: [ServerTool]
    let maxTokens: Int
    let reasoning: Reasoning
    let responseFormat: CompletionResponseFormat?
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

private enum CompletionResponseFormat: Encodable {
    case batch(BatchResponseFormat)
    case collection(CollectionResponseFormat)
    case artist(ArtistResearchResponseFormat)

    func encode(to encoder: Encoder) throws {
        switch self {
        case .batch(let value): try value.encode(to: encoder)
        case .collection(let value): try value.encode(to: encoder)
        case .artist(let value): try value.encode(to: encoder)
        }
    }
}

private struct ArtistResearchResult: Decodable {
    let usable: Bool
    let biography: String
    let sourceURLs: [String]
}

private struct ArtistResearchResponseFormat: Encodable {
    let type = "json_schema"
    let jsonSchema = JSONSchema()

    enum CodingKeys: String, CodingKey {
        case type
        case jsonSchema = "json_schema"
    }

    struct JSONSchema: Encodable {
        let name = "dj_artist_biography"
        let strict = true
        let schema = ObjectSchema()
    }

    struct ObjectSchema: Encodable {
        let type = "object"
        let properties = [
            "usable": FieldSchema(type: "boolean"),
            "biography": FieldSchema(type: "string"),
            "sourceURLs": FieldSchema(type: "array", items: FieldSchema(type: "string"))
        ]
        let required = ["usable", "biography", "sourceURLs"]
        let additionalProperties = false

        enum CodingKeys: String, CodingKey {
            case type, properties, required
            case additionalProperties = "additionalProperties"
        }
    }

    struct FieldSchema: Encodable {
        let type: String
        var items: FieldSchemaBox?

        init(type: String, items: FieldSchema? = nil) {
            self.type = type
            self.items = items.map { FieldSchemaBox(type: $0.type) }
        }
    }

    struct FieldSchemaBox: Encodable {
        let type: String
    }
}

private struct CollectionAnalysisResult: Decodable {
    let usable: Bool
    let confidence: Double
    let theme: String
    let facts: [String]
    let sourceURLs: [String]
}

private struct CollectionResponseFormat: Encodable {
    let type = "json_schema"
    let jsonSchema = JSONSchema()

    enum CodingKeys: String, CodingKey {
        case type
        case jsonSchema = "json_schema"
    }

    struct JSONSchema: Encodable {
        let name = "dj_collection_context"
        let strict = true
        let schema = ObjectSchema()
    }

    struct ObjectSchema: Encodable {
        let type = "object"
        let properties = [
            "usable": FieldSchema(type: "boolean"),
            "confidence": FieldSchema(type: "number"),
            "theme": FieldSchema(type: "string"),
            "facts": FieldSchema(type: "array", items: FieldSchema(type: "string")),
            "sourceURLs": FieldSchema(type: "array", items: FieldSchema(type: "string"))
        ]
        let required = ["usable", "confidence", "theme", "facts", "sourceURLs"]
        let additionalProperties = false

        enum CodingKeys: String, CodingKey {
            case type, properties, required
            case additionalProperties = "additionalProperties"
        }
    }

    struct FieldSchema: Encodable {
        let type: String
        var items: FieldSchemaBox?

        init(type: String, items: FieldSchema? = nil) {
            self.type = type
            self.items = items.map { FieldSchemaBox(type: $0.type) }
        }
    }

    struct FieldSchemaBox: Encodable {
        let type: String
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
    let model: String?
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
    case invalidCollectionResponse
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
        case .invalidCollectionResponse:
            "Collection analysis did not return the expected JSON."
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
