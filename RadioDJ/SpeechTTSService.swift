import AVFoundation
import Foundation
import OSLog

struct SpeechVoiceOption: Identifiable, Hashable {
    let identifier: String
    let name: String
    let language: String

    var id: String { identifier }
    var menuTitle: String { "\(name) (\(language))" }
}

@MainActor
final class SpeechTTSService: NSObject, TTSService, @preconcurrency AVSpeechSynthesizerDelegate {
    private static let chineseVoiceKey = "RadioDJ.selectedChineseVoiceIdentifier"
    private static let englishVoiceKey = "RadioDJ.selectedEnglishVoiceIdentifier"

    private struct AudioSessionSnapshot {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let routeSharingPolicy: AVAudioSession.RouteSharingPolicy
        let options: AVAudioSession.CategoryOptions
    }

    private struct ActiveSpeech {
        let utterances: [AVSpeechUtterance]
        let continuation: CheckedContinuation<Void, Error>
        let audioSessionSnapshot: AudioSessionSnapshot
    }

    private enum SpeechLanguage {
        case chinese
        case english

        var voiceCode: String {
            switch self {
            case .chinese: "zh-CN"
            case .english: "en-US"
            }
        }
    }

    private let logger = Logger(subsystem: "RadioDJ", category: "SpeechTTS")
    private let synthesizer = AVSpeechSynthesizer()
    private var activeSpeech: ActiveSpeech?
    private(set) var selectedChineseVoiceIdentifier = ""
    private(set) var selectedEnglishVoiceIdentifier = ""

    var chineseVoiceOptions: [SpeechVoiceOption] {
        voiceOptions(languagePrefix: "zh")
    }

    var englishVoiceOptions: [SpeechVoiceOption] {
        voiceOptions(languagePrefix: "en")
    }

    override init() {
        super.init()
        synthesizer.delegate = self
        selectedChineseVoiceIdentifier = preferredVoiceIdentifier(
            savedKey: Self.chineseVoiceKey,
            language: "zh-CN"
        )
        selectedEnglishVoiceIdentifier = preferredVoiceIdentifier(
            savedKey: Self.englishVoiceKey,
            language: "en-US"
        )
    }

    func selectChineseVoice(identifier: String) {
        guard chineseVoiceOptions.contains(where: { $0.identifier == identifier }) else { return }
        selectedChineseVoiceIdentifier = identifier
        UserDefaults.standard.set(identifier, forKey: Self.chineseVoiceKey)
    }

    func selectEnglishVoice(identifier: String) {
        guard englishVoiceOptions.contains(where: { $0.identifier == identifier }) else { return }
        selectedEnglishVoiceIdentifier = identifier
        UserDefaults.standard.set(identifier, forKey: Self.englishVoiceKey)
    }

    private func voiceOptions(languagePrefix: String) -> [SpeechVoiceOption] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(languagePrefix) }
            .map { SpeechVoiceOption(identifier: $0.identifier, name: $0.name, language: $0.language) }
            .sorted { $0.menuTitle.localizedStandardCompare($1.menuTitle) == .orderedAscending }
    }

    private func preferredVoiceIdentifier(savedKey: String, language: String) -> String {
        if let saved = UserDefaults.standard.string(forKey: savedKey),
           AVSpeechSynthesisVoice(identifier: saved) != nil {
            return saved
        }
        return AVSpeechSynthesisVoice(language: language)?.identifier ?? ""
    }

    func estimatedDuration(for text: String) -> TimeInterval {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hanCount = trimmedText.unicodeScalars.reduce(into: 0) { count, scalar in
            if scalar.properties.generalCategory == .otherLetter {
                count += 1
            }
        }
        let nonHanWordCount = trimmedText
            .split { $0.isWhitespace || $0.isPunctuation }
            .filter { word in word.unicodeScalars.contains { $0.properties.generalCategory != .otherLetter } }
            .count

        // This is a scheduling estimate, not a promise about AVSpeechSynthesizer's final timing.
        let speechUnits = Double(hanCount) + Double(nonHanWordCount) * 2.0
        return max(1, speechUnits / 3.8)
    }

    func speak(_ text: String) async throws {
        try await speak(text, systemDuckingEnabled: true)
    }

    func speak(_ text: String, systemDuckingEnabled: Bool) async throws {
        try Task.checkCancellation()
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            throw SpeechTTSError.emptyText
        }
        guard activeSpeech == nil else {
            throw SpeechTTSError.alreadySpeaking
        }

        let audioSession = AVAudioSession.sharedInstance()
        let snapshot = AudioSessionSnapshot(
            category: audioSession.category,
            mode: audioSession.mode,
            routeSharingPolicy: audioSession.routeSharingPolicy,
            options: audioSession.categoryOptions
        )

        do {
            // This service owns this temporary activation. Apple documents that
            // ducking lasts from activation until deactivation.
            let options: AVAudioSession.CategoryOptions = systemDuckingEnabled
                ? [.duckOthers, .interruptSpokenAudioAndMixWithOthers]
                : [.mixWithOthers]
            try audioSession.setCategory(.playback, mode: .voicePrompt, options: options)
            try audioSession.setActive(true)
        } catch {
            try? restoreAudioSessionConfiguration(snapshot, on: audioSession)
            throw error
        }

        if Task.isCancelled {
            let cleanupError = deactivateOwnedAudioSession(restoring: snapshot)
            throw cleanupError ?? CancellationError()
        }

        let utterances = speechSegments(for: trimmedText).map { segment in
            let utterance = AVSpeechUtterance(string: segment.text)
            let selectedIdentifier = segment.language == .chinese
                ? selectedChineseVoiceIdentifier
                : selectedEnglishVoiceIdentifier
            utterance.voice = AVSpeechSynthesisVoice(identifier: selectedIdentifier)
                ?? AVSpeechSynthesisVoice(language: segment.language.voiceCode)
            utterance.rate = 0.60
            utterance.pitchMultiplier = 1.0
            utterance.volume = 1.0
            return utterance
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                activeSpeech = ActiveSpeech(
                    utterances: utterances,
                    continuation: continuation,
                    audioSessionSnapshot: snapshot
                )
                for utterance in utterances {
                    synthesizer.speak(utterance)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.stop()
            }
        }
    }

    func stop() {
        guard activeSpeech != nil else {
            return
        }

        synthesizer.stopSpeaking(at: .immediate)
        finishActiveSpeech(with: .failure(CancellationError()))
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard activeSpeech?.utterances.last === utterance else {
            return
        }
        finishActiveSpeech(with: .success(()))
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        guard activeSpeech?.utterances.contains(where: { $0 === utterance }) == true else {
            return
        }
        finishActiveSpeech(with: .failure(CancellationError()))
    }

    private func speechSegments(for text: String) -> [(text: String, language: SpeechLanguage)] {
        var segments: [(text: String, language: SpeechLanguage)] = []
        var currentText = ""
        var currentLanguage: SpeechLanguage?
        var neutralText = ""

        for character in text {
            guard let language = speechLanguage(for: character) else {
                neutralText.append(character)
                continue
            }

            if let currentLanguage, currentLanguage != language {
                currentText += neutralText
                segments.append((currentText, currentLanguage))
                currentText = ""
            } else {
                currentText += neutralText
            }
            currentLanguage = language
            neutralText = ""
            currentText.append(character)
        }

        if let currentLanguage {
            segments.append((currentText + neutralText, currentLanguage))
        } else {
            segments.append((text, .chinese))
        }
        return segments
    }

    private func speechLanguage(for character: Character) -> SpeechLanguage? {
        for scalar in character.unicodeScalars {
            let value = scalar.value
            if (65...90).contains(value) || (97...122).contains(value)
                || (0x00C0...0x024F).contains(value) || (0x1E00...0x1EFF).contains(value) {
                return .english
            }
            if (0x3400...0x9FFF).contains(value) || (0xF900...0xFAFF).contains(value)
                || (0x20000...0x2FA1F).contains(value) {
                return .chinese
            }
        }
        return nil
    }

    private func finishActiveSpeech(with result: Result<Void, Error>) {
        guard let speech = activeSpeech else {
            return
        }
        activeSpeech = nil

        let cleanupError = deactivateOwnedAudioSession(restoring: speech.audioSessionSnapshot)
        if let cleanupError {
            speech.continuation.resume(throwing: cleanupError)
            return
        }

        switch result {
        case .success:
            speech.continuation.resume()
        case .failure(let error):
            speech.continuation.resume(throwing: error)
        }
    }

    private func deactivateOwnedAudioSession(restoring snapshot: AudioSessionSnapshot) -> Error? {
        let audioSession = AVAudioSession.sharedInstance()
        var cleanupError: Error?

        do {
            try audioSession.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            cleanupError = error
            logger.error("Failed to deactivate temporary speech audio session: \(error.localizedDescription, privacy: .public)")
        }

        do {
            try restoreAudioSessionConfiguration(snapshot, on: audioSession)
        } catch {
            cleanupError = cleanupError ?? error
            logger.error("Failed to restore audio session configuration: \(error.localizedDescription, privacy: .public)")
        }

        if let cleanupError {
            return SpeechTTSError.audioSessionCleanupFailed(cleanupError.localizedDescription)
        }
        return nil
    }

    private func restoreAudioSessionConfiguration(
        _ snapshot: AudioSessionSnapshot,
        on audioSession: AVAudioSession
    ) throws {
        try audioSession.setCategory(
            snapshot.category,
            mode: snapshot.mode,
            policy: snapshot.routeSharingPolicy,
            options: snapshot.options
        )
    }
}

private enum SpeechTTSError: LocalizedError {
    case emptyText
    case alreadySpeaking
    case audioSessionCleanupFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyText:
            "There is no DJ script to speak."
        case .alreadySpeaking:
            "A DJ commentary is already playing."
        case .audioSessionCleanupFailed(let detail):
            "DJ commentary ended, but its audio session could not be fully released: \(detail)"
        }
    }
}
