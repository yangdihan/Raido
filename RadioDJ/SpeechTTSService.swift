import AVFoundation
import Foundation
import OSLog

struct SpeechVoiceOption: Identifiable, Hashable {
    let identifier: String
    let name: String
    let detail: String
    var id: String { identifier }
    var menuTitle: String { "\(name) · \(detail)" }
}

enum SpeechTTSModel: String, CaseIterable, Identifiable {
    case geminiFlash = "google/gemini-3.8-flash-tts"
    case flash = "qwen/qwen-audio-3.0-tts-flash"
    case plus = "qwen/qwen-audio-3.0-tts-plus"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .geminiFlash: "Gemini 3.8 Flash"
        case .flash: "Qwen 3.0 Flash"
        case .plus: "Qwen 3.0 Plus"
        }
    }
    var supportsDeliveryInstructions: Bool { self == .geminiFlash }
    var responseFormat: String { self == .geminiFlash ? "pcm" : "mp3" }

    // Keep each voice attached to the model that accepts it.
    var voices: [SpeechVoiceOption] {
        switch self {
        case .geminiFlash:
            [.init(identifier: "Gacrux", name: "Gacrux", detail: "成熟女声 · 多语言")]
        case .flash:
            [
                .init(identifier: "longanhuan_v3.6", name: "龙安欢", detail: "中英双语 · 女"),
                .init(identifier: "loongjohn", name: "Loong John", detail: "英语 · 男")
            ]
        case .plus:
            [
                .init(identifier: "longanlingxin", name: "龙安灵心", detail: "中英双语 · 温暖女声"),
                .init(identifier: "longanlufeng", name: "龙安鲁风", detail: "中英双语 · 明朗男声")
            ]
        }
    }
}

enum SpeechPreparedAudio {
    case remote(Data, duration: TimeInterval)
    case system

    var duration: TimeInterval? {
        if case .remote(_, let duration) = self { return duration }
        return nil
    }

    var usesSystemVoice: Bool {
        if case .system = self { return true }
        return false
    }
}

@MainActor
final class SpeechTTSService: NSObject, TTSService, AVAudioPlayerDelegate, @preconcurrency AVSpeechSynthesizerDelegate {
    private static let modelKey = "RadioDJ.qwenTTSModel"
    private static let voiceKey = "RadioDJ.qwenTTSVoice"
    private static let deliveryInstructionsKey = "RadioDJ.ttsDeliveryInstructions"
    private static let lastAppliedDefaultInstructionsKey = "RadioDJ.ttsLastAppliedDefaultInstructions"
    private static let presetVersionKey = "RadioDJ.qwenTTSPresetVersion"
    private static let defaultModel: SpeechTTSModel = .geminiFlash
    private static let defaultVoice = "Gacrux"
    // Migration marker only. Change defaultDeliveryInstructions to change the app's default.
    private static let legacyDefaultDeliveryInstructions = "用中文普通话，以成熟稳重的女性电台主持人口吻播报。声音尽量处于中低音区，带一点轻微沙哑的质感；语速稍慢，自然、克制、温暖。对歌名和艺人名稍作强调，保持清晰，避免夸张表演。"
    static let defaultDeliveryInstructions = "主体为中文普通话，出现英文时，请使用美式发音。对歌名和艺人名稍作强调，保持清晰。声音尽量处于中低音区，带一点轻微沙哑的质感。"

    private struct AudioSessionSnapshot {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let routeSharingPolicy: AVAudioSession.RouteSharingPolicy
        let options: AVAudioSession.CategoryOptions
    }

    private let logger = Logger(subsystem: "RadioDJ", category: "SpeechTTS")
    private var activeID: UUID?
    private var player: AVAudioPlayer?
    private let systemSynthesizer = AVSpeechSynthesizer()
    private var systemUtterance: AVSpeechUtterance?
    private var playbackContinuation: CheckedContinuation<Void, Error>?
    private var audioSessionSnapshot: AudioSessionSnapshot?
    private(set) var selectedModel: SpeechTTSModel
    private(set) var selectedVoiceIdentifier: String
    private(set) var deliveryInstructions: String

    override init() {
        // Apply the chosen preset once, including on devices with an earlier saved selection.
        if UserDefaults.standard.integer(forKey: Self.presetVersionKey) < 4 {
            UserDefaults.standard.set(Self.defaultModel.rawValue, forKey: Self.modelKey)
            UserDefaults.standard.set(Self.defaultVoice, forKey: Self.voiceKey)
            UserDefaults.standard.set(Self.defaultDeliveryInstructions, forKey: Self.deliveryInstructionsKey)
            UserDefaults.standard.set(4, forKey: Self.presetVersionKey)
        }
        if UserDefaults.standard.integer(forKey: Self.presetVersionKey) < 5 {
            if UserDefaults.standard.string(forKey: Self.deliveryInstructionsKey) == Self.legacyDefaultDeliveryInstructions {
                UserDefaults.standard.set(Self.defaultDeliveryInstructions, forKey: Self.deliveryInstructionsKey)
            }
            UserDefaults.standard.set(5, forKey: Self.presetVersionKey)
        }
        let savedInstructions = UserDefaults.standard.string(forKey: Self.deliveryInstructionsKey)
        let lastAppliedDefault = UserDefaults.standard.string(forKey: Self.lastAppliedDefaultInstructionsKey)
        let knownOlderDefaults: Set<String> = [
            Self.legacyDefaultDeliveryInstructions,
            "用中文普通话，以成熟稳重的女性电台主持人口吻播报。声音尽量处于中低音区，带一点轻微沙哑的质感；语速稍快、节奏利落，自然、克制、温暖。对歌名和艺人名稍作强调，保持清晰，避免夸张表演。"
        ]
        if let savedInstructions,
           savedInstructions == lastAppliedDefault
                || (lastAppliedDefault == nil && knownOlderDefaults.contains(savedInstructions)) {
            UserDefaults.standard.set(Self.defaultDeliveryInstructions, forKey: Self.deliveryInstructionsKey)
        }
        UserDefaults.standard.set(Self.defaultDeliveryInstructions, forKey: Self.lastAppliedDefaultInstructionsKey)
        let savedModel = UserDefaults.standard.string(forKey: Self.modelKey)
        let model = savedModel.flatMap(SpeechTTSModel.init(rawValue:)) ?? Self.defaultModel
        selectedModel = model
        let savedVoice = UserDefaults.standard.string(forKey: Self.voiceKey)
        selectedVoiceIdentifier = model.voices.first(where: { $0.identifier == savedVoice })?.identifier
            ?? (model == Self.defaultModel ? Self.defaultVoice : model.voices[0].identifier)
        deliveryInstructions = UserDefaults.standard.string(forKey: Self.deliveryInstructionsKey)
            ?? Self.defaultDeliveryInstructions
        super.init()
    }

    func selectModel(_ model: SpeechTTSModel) {
        selectedModel = model
        if !model.voices.contains(where: { $0.identifier == selectedVoiceIdentifier }) {
            selectedVoiceIdentifier = model.voices[0].identifier
        }
        UserDefaults.standard.set(model.rawValue, forKey: Self.modelKey)
        UserDefaults.standard.set(selectedVoiceIdentifier, forKey: Self.voiceKey)
    }

    func selectVoice(_ identifier: String) {
        guard selectedModel.voices.contains(where: { $0.identifier == identifier }) else { return }
        selectedVoiceIdentifier = identifier
        UserDefaults.standard.set(identifier, forKey: Self.voiceKey)
    }

    func setDeliveryInstructions(_ instructions: String) {
        deliveryInstructions = instructions
        UserDefaults.standard.set(instructions, forKey: Self.deliveryInstructionsKey)
    }

    func restoreDefaultDeliveryInstructions() {
        setDeliveryInstructions(Self.defaultDeliveryInstructions)
    }

    static func effectiveDeliveryInstructions(
        base: String,
        personality: DJPersonalityProfile
    ) -> String {
        var parts: [String] = []
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBase.isEmpty { parts.append(trimmedBase) }
        switch personality.talkativeness {
        case .one: parts.append("播报简洁利落，句间适当留白。")
        case .two: break
        case .three: parts.append("长段播报保持层次和自然节奏，不要赶。")
        }
        switch personality.knowledgeDensity {
        case .one:
            if personality.humorEdge != .one {
                parts.append("比喻和意象处略带画面感，但不要夸张表演。")
            }
        case .two: break
        case .three: parts.append("音乐术语和具体信息读得清晰、从容。")
        }
        switch personality.humorEdge {
        case .one: parts.append("语气沉静克制、保持客观距离，避免调侃腔。")
        case .two: parts.append("机智处保持轻松友善，不刻意抖包袱。")
        case .three: parts.append("讽刺处带一点嘲讽挑逗的语气，不要持续用力。")
        }
        return parts.joined(separator: "\n")
    }

    func estimatedDuration(for text: String) -> TimeInterval {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hanCount = trimmed.unicodeScalars.reduce(into: 0) { count, scalar in
            if scalar.properties.generalCategory == .otherLetter { count += 1 }
        }
        let wordCount = trimmed.split { $0.isWhitespace || $0.isPunctuation }
            .filter { $0.unicodeScalars.contains { $0.properties.generalCategory != .otherLetter } }
            .count
        return max(1, (Double(hanCount) + Double(wordCount) * 2) / 4.6)
    }

    func prepare(
        _ text: String,
        openRouterAPIKey: String,
        personality: DJPersonalityProfile
    ) async throws -> SpeechPreparedAudio {
        try Task.checkCancellation()
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw SpeechTTSError.emptyText }
        let apiKey = openRouterAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { return .system }

        do {
            let data = try await synthesizeWithOpenRouter(input, apiKey: apiKey, personality: personality)
            try Task.checkCancellation()
            let duration = try AVAudioPlayer(data: data).duration
            guard duration.isFinite, duration > 0 else { throw SpeechTTSError.invalidResponse }
            return .remote(data, duration: duration)
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            logger.warning("OpenRouter TTS unavailable; using AVSpeechSynthesizer: \(error.localizedDescription, privacy: .public)")
            return .system
        }
    }

    func speak(
        _ text: String,
        openRouterAPIKey: String,
        personality: DJPersonalityProfile,
        systemDuckingEnabled: Bool
    ) async throws {
        let prepared = try await prepare(text, openRouterAPIKey: openRouterAPIKey, personality: personality)
        try await playPrepared(prepared, text: text, systemDuckingEnabled: systemDuckingEnabled)
    }

    func playPrepared(_ prepared: SpeechPreparedAudio, text: String, systemDuckingEnabled: Bool) async throws {
        try Task.checkCancellation()
        guard activeID == nil else { throw SpeechTTSError.alreadySpeaking }
        let id = UUID()
        activeID = id

        do {
            switch prepared {
            case .remote(let data, _):
                try await play(data, id: id, systemDuckingEnabled: systemDuckingEnabled)
            case .system:
                try await playWithSystemVoice(text, id: id, systemDuckingEnabled: systemDuckingEnabled)
            }
        } catch {
            if activeID == id { finish(with: .failure(error)) }
            throw error
        }
    }

    private func synthesizeWithOpenRouter(
        _ input: String,
        apiKey: String,
        personality: DJPersonalityProfile
    ) async throws -> Data {
        let model = selectedModel
        let voice = selectedVoiceIdentifier
        let instructions = Self.effectiveDeliveryInstructions(
            base: deliveryInstructions,
            personality: personality
        )
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Radio DJ", forHTTPHeaderField: "X-Title")
        request.httpBody = try JSONEncoder().encode(SpeechRequest(
            model: model.rawValue,
            input: input,
            voice: voice,
            instructions: model.supportsDeliveryInstructions ? instructions.nilIfEmpty : nil,
            responseFormat: model.responseFormat
        ))
        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data, provider: "OpenRouter")
        let contentType = (response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if model == .geminiFlash {
            guard contentType.hasPrefix("audio/pcm"),
                  contentType.contains("rate=24000"),
                  contentType.contains("channels=1") else {
                throw SpeechTTSError.invalidResponse
            }
            return try wrapPCMInWAV(data)
        }
        guard !data.isEmpty, contentType.hasPrefix("audio/mpeg") else {
            throw SpeechTTSError.invalidResponse
        }
        return data
    }

    private func wrapPCMInWAV(_ pcm: Data) throws -> Data {
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2),
              let dataSize = UInt32(exactly: pcm.count),
              dataSize <= UInt32.max - 36 else {
            throw SpeechTTSError.invalidResponse
        }

        var wav = Data(capacity: 44 + pcm.count)
        func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8)
        appendLittleEndian(dataSize + 36)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        appendLittleEndian(UInt32(16)) // PCM format chunk size
        appendLittleEndian(UInt16(1))  // Linear PCM
        appendLittleEndian(UInt16(1))  // Mono
        appendLittleEndian(UInt32(24_000))
        appendLittleEndian(UInt32(48_000)) // 24 kHz * 16 bits / 8
        appendLittleEndian(UInt16(2)) // Bytes per sample frame
        appendLittleEndian(UInt16(16))
        wav.append(contentsOf: "data".utf8)
        appendLittleEndian(dataSize)
        wav.append(pcm)
        return wav
    }

    private func validate(_ response: URLResponse, data: Data, provider: String) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SpeechTTSError.invalidResponse
        }
        guard 200..<300 ~= httpResponse.statusCode else {
            let detail = String(data: data.prefix(1000), encoding: .utf8) ?? "No response body"
            throw SpeechTTSError.server(provider, httpResponse.statusCode, detail)
        }
    }

    func stop() {
        guard activeID != nil else { return }
        player?.stop()
        systemSynthesizer.stopSpeaking(at: .immediate)
        finish(with: .failure(CancellationError()))
    }

    private func configureAudioSession(systemDuckingEnabled: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        audioSessionSnapshot = AudioSessionSnapshot(
            category: session.category, mode: session.mode,
            routeSharingPolicy: session.routeSharingPolicy, options: session.categoryOptions
        )
        let options: AVAudioSession.CategoryOptions = systemDuckingEnabled
            ? [.duckOthers, .interruptSpokenAudioAndMixWithOthers] : [.mixWithOthers]
        try session.setCategory(.playback, mode: .voicePrompt, options: options)
        try session.setActive(true)
    }

    private func play(_ data: Data, id: UUID, systemDuckingEnabled: Bool) async throws {
        guard activeID == id else { throw CancellationError() }
        try configureAudioSession(systemDuckingEnabled: systemDuckingEnabled)
        let audioPlayer = try AVAudioPlayer(data: data)
        audioPlayer.delegate = self
        player = audioPlayer
        guard audioPlayer.play() else { throw SpeechTTSError.playbackFailed }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                playbackContinuation = continuation
                if Task.isCancelled { stop() }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.stop() }
        }
    }

    private func playWithSystemVoice(_ text: String, id: UUID, systemDuckingEnabled: Bool) async throws {
        guard activeID == id else { throw CancellationError() }
        try configureAudioSession(systemDuckingEnabled: systemDuckingEnabled)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.60
        systemUtterance = utterance
        systemSynthesizer.delegate = self
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                playbackContinuation = continuation
                systemSynthesizer.speak(utterance)
                if Task.isCancelled { stop() }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.stop() }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard systemUtterance === utterance else { return }
        finish(with: .success(()))
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        guard systemUtterance === utterance else { return }
        finish(with: .failure(CancellationError()))
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard self.player === player else { return }
        finish(with: flag ? .success(()) : .failure(SpeechTTSError.playbackFailed))
    }

    private func finish(with result: Result<Void, Error>) {
        guard activeID != nil else { return }
        activeID = nil
        player?.delegate = nil
        player = nil
        systemUtterance = nil
        var finalResult = result
        if let snapshot = audioSessionSnapshot {
            audioSessionSnapshot = nil
            let session = AVAudioSession.sharedInstance()
            var cleanupError: Error?
            do {
                try session.setActive(false, options: .notifyOthersOnDeactivation)
            } catch {
                cleanupError = error
                logger.error("Failed to deactivate speech audio session: \(error.localizedDescription, privacy: .public)")
            }
            do {
                try session.setCategory(snapshot.category, mode: snapshot.mode,
                                        policy: snapshot.routeSharingPolicy, options: snapshot.options)
            } catch {
                cleanupError = cleanupError ?? error
                logger.error("Failed to restore audio session category: \(error.localizedDescription, privacy: .public)")
            }
            if let cleanupError {
                finalResult = .failure(SpeechTTSError.audioSessionCleanupFailed(cleanupError.localizedDescription))
            }
        }
        if let continuation = playbackContinuation {
            playbackContinuation = nil
            continuation.resume(with: finalResult)
        }
    }
}

private struct SpeechRequest: Encodable {
    let model: String
    let input: String
    let voice: String
    let instructions: String?
    let responseFormat: String

    enum CodingKeys: String, CodingKey {
        case model, input, voice, instructions
        case responseFormat = "response_format"
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private enum SpeechTTSError: LocalizedError {
    case emptyText, alreadySpeaking, invalidResponse, playbackFailed
    case missingAPIKey(String)
    case server(String, Int, String)
    case audioSessionCleanupFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyText: "There is no DJ script to speak."
        case .missingAPIKey(let provider): "请先在 Metadata 页面填写并保存\(provider) API key。"
        case .alreadySpeaking: "A DJ commentary is already playing."
        case .invalidResponse: "语音服务未返回可播放的音频。"
        case .playbackFailed: "The generated audio could not be played."
        case .server(let provider, let code, let detail): "\(provider) TTS returned HTTP \(code): \(detail)"
        case .audioSessionCleanupFailed(let detail):
            "DJ commentary ended, but its audio session could not be fully released: \(detail)"
        }
    }
}
