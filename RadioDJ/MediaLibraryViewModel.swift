import Foundation
import MusicKit
import OSLog

enum OpenRouterRequestPhase: Equatable {
    case idle
    case promptSent
    case waitingForResponse
    case generated
    case failed
}

enum SpeechRequestPhase: Equatable {
    case idle, preparing, ready, fallbackReady, playing, fallbackPlaying, completed, failed
}

private struct DJBatchCachedScript {
    let transitionKey: DJTransitionKey
    let script: String
}

@MainActor
final class MediaLibraryViewModel: ObservableObject {
    let activeProviderName = "Native MusicKit"
    @Published private(set) var diagnostics = ProviderDiagnostics.empty
    @Published private(set) var playlists: [PlaylistSummary] = []
    @Published private(set) var allSongCount = 0
    @Published private(set) var playbackQueue = PlaybackQueueState()
    @Published private(set) var isLoading = false
    @Published private(set) var playbackStatus = "Stopped"
    @Published private(set) var playbackMode = "顺序播放"
    @Published private(set) var playbackTime: TimeInterval = 0
    @Published private(set) var playbackQueueIndex: Int?
    @Published private(set) var playbackError: String?
    @Published private(set) var playbackQueueDiagnostic = "Queue not prepared"
    @Published private(set) var djScript: String?
    @Published private(set) var djScriptEstimatedDuration: TimeInterval = 0
    @Published private(set) var isSpeakingDJScript = false
    @Published private(set) var isGeneratingDJScript = false
    @Published private(set) var isGeneratingBatchDJScript = false
    @Published private(set) var batchGenerationStatus = "尚无预存列表串场词"
    @Published private(set) var batchScriptsPreview: [Int: String] = [:]
    @Published private(set) var batchPreviewSongs: [SongSummary] = []
    @Published private(set) var lastBatchSystemPrompt: String?
    @Published private(set) var commentaryPlaybackStatus = "尚未播报串场词"
    @Published private(set) var openRouterRequestPhase: OpenRouterRequestPhase = .idle
    @Published private(set) var speechRequestPhase: SpeechRequestPhase = .idle
    @Published var openRouterAPIKey = ""
    @Published private(set) var openRouterStatusMessage = "API key not saved"
    @Published private(set) var hasSavedOpenRouterAPIKey = false
    @Published var autoDJEnabled = true {
        didSet {
            if autoDJEnabled {
                refreshSpeechPreparationForSettingsChange()
            } else if !isSpeakingDJScript {
                cancelSpeechPreparation()
            }
        }
    }
    @Published var precisionFadeEnabled = false
    @Published var selectedTab = 1
    @Published private(set) var djPersonality = DJPersonalityProfile.default
    @Published private(set) var selectedTTSModel: SpeechTTSModel = .geminiFlash
    @Published private(set) var selectedSpeechVoiceIdentifier = ""
    @Published private(set) var speechDeliveryInstructions = ""
    @Published private(set) var lastDJPromptResolution: DJPromptResolution?

    private var provider: MusicLibraryProvider
    private var songsByPlaylistID: [String: [SongSummary]] = [:]
    private var tracksByPlaylistID: [String: [Track]] = [:]
    private let logger = Logger(subsystem: "RadioDJ", category: "CommentaryLifecycle")
    private let player = ApplicationMusicPlayer.shared
    private let precisionPlayer = PrecisionFadeMusicPlayer()
    private let ttsService = SpeechTTSService()
    private let openRouterKeyStore = OpenRouterKeyStore()
    private var nativeQueueSongs: [SongSummary] = []
    private var queueResolutionIssue: String?
    private var playbackMonitor: Task<Void, Never>?
    private var playbackPreparationGeneration = 0
    private var commentaryPreparationTask: Task<Void, Never>?
    private var commentaryPlaybackTask: Task<Void, Never>?
    private var precisionTransitionTask: Task<Void, Never>?
    private var commentaryGeneration = 0
    private var commentaryCache: [DJTransitionKey: String] = [:]
    @Published private var batchCommentaryCache: [Int: DJBatchCachedScript] = [:]
    private var activeTransitionKey: DJTransitionKey?
    private var playingTransitionKey: DJTransitionKey?
    private var commentaryPlaybackID: UUID?
    private var speechPreparationID: UUID?
    private var speechDisplayID: UUID?
    private var speechPreparationTask: Task<SpeechPreparedAudio, Error>?
    private var speechPreparedPairKey: DJTransitionKey?
    private var speechPreparedScript: String?
    private var openRouterGenerationID: UUID?
    private var batchGenerationID: UUID?
    private var djScriptPairKey: DJTransitionKey?
    @Published private(set) var djScriptFromBatch = false
    private var spokenDJPairKey: DJTransitionKey?

    init() {
        provider = NativeMusicKitProvider()
        selectedTTSModel = ttsService.selectedModel
        selectedSpeechVoiceIdentifier = ttsService.selectedVoiceIdentifier
        speechDeliveryInstructions = ttsService.deliveryInstructions
        if let savedAPIKey = openRouterKeyStore.load() {
            openRouterAPIKey = savedAPIKey
            hasSavedOpenRouterAPIKey = true
            openRouterStatusMessage = "API key loaded from iPhone Keychain"
        } else if let defaultAPIKey = openRouterKeyStore.loadDebugDefault() {
            openRouterAPIKey = defaultAPIKey
            openRouterStatusMessage = "Using Debug default API key from .env"
        }
    }

    var canLoadLibrary: Bool {
        diagnostics.authorizationStatus != "Denied"
    }

    let openRouterModel = OpenRouterDJScriptService.defaultModel

    var hasOpenRouterAPIKey: Bool {
        !openRouterAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var openRouterKeySourceDescription: String {
        if hasSavedOpenRouterAPIKey {
            return "iPhone Keychain"
        }
        if openRouterKeyStore.loadDebugDefault() != nil {
            return "Debug .env default"
        }
        return "Not configured"
    }

    var currentDJSystemPrompt: String {
        DJCommentaryPrompt.system(profile: djPersonality)
    }

    var batchWindowSongCount: Int {
        return playbackQueue.songs.count
    }

    var batchPlannedBatchCount: Int {
        DJCommentaryPrompt.batchSongRanges(songCount: batchWindowSongCount).count
    }

    var batchPlannedScriptCount: Int {
        DJCommentaryPrompt.batchSongRanges(songCount: batchWindowSongCount)
            .reduce(0) { $0 + $1.count - 1 }
    }

    var batchBoundaryOrdinals: [Int] {
        guard batchWindowSongCount > DJCommentaryPrompt.maxBatchSongCount else { return [] }
        return Array(stride(
            from: DJCommentaryPrompt.maxBatchSongCount,
            to: batchWindowSongCount,
            by: DJCommentaryPrompt.maxBatchSongCount
        ))
    }

    var canGenerateBatchDJScript: Bool {
        batchWindowSongCount >= 2
            && hasOpenRouterAPIKey
            && !isShufflePlaybackActive
            && !isGeneratingBatchDJScript
    }

    var batchCachedScriptCount: Int {
        batchCommentaryCache.count
    }

    var currentDJScriptSourceDescription: String {
        guard playbackQueue.nextSong != nil else { return "当前没有待播转场" }
        guard djScript != nil else {
            return isGeneratingDJScript ? "当前转场正在单段生成" : "当前转场尚未准备好台词"
        }
        return djScriptFromBatch ? "当前转场已读取预存列表台词" : "当前转场使用单段生成台词"
    }

    func batchPreviewIsCached(_ ordinal: Int) -> Bool {
        guard let script = batchScriptsPreview[ordinal],
              batchPreviewSongs.indices.contains(ordinal),
              let cached = batchCommentaryCache[ordinal - 1] else {
            return false
        }
        let key = DJTransitionKey(
            currentSong: batchPreviewSongs[ordinal - 1],
            nextSong: batchPreviewSongs[ordinal]
        )
        return cached.transitionKey == key && cached.script == script
    }

    private var isShufflePlaybackActive: Bool {
        !precisionFadeEnabled && player.state.shuffleMode == .songs
    }

    var speechVoiceOptions: [SpeechVoiceOption] {
        selectedTTSModel.voices
    }

    func selectTTSModel(_ model: SpeechTTSModel) {
        ttsService.selectModel(model)
        selectedTTSModel = ttsService.selectedModel
        selectedSpeechVoiceIdentifier = ttsService.selectedVoiceIdentifier
        refreshSpeechPreparationForSettingsChange()
    }

    func selectSpeechVoice(_ identifier: String) {
        ttsService.selectVoice(identifier)
        selectedSpeechVoiceIdentifier = ttsService.selectedVoiceIdentifier
        refreshSpeechPreparationForSettingsChange()
    }

    func setSpeechDeliveryInstructions(_ instructions: String) {
        ttsService.setDeliveryInstructions(instructions)
        speechDeliveryInstructions = ttsService.deliveryInstructions
        refreshSpeechPreparationForSettingsChange(delayNanoseconds: 500_000_000)
    }

    func restoreDefaultSpeechDeliveryInstructions() {
        ttsService.restoreDefaultDeliveryInstructions()
        speechDeliveryInstructions = ttsService.deliveryInstructions
        refreshSpeechPreparationForSettingsChange()
    }

    var isUsingDefaultSpeechDeliveryInstructions: Bool {
        speechDeliveryInstructions == SpeechTTSService.defaultDeliveryInstructions
    }

    var effectiveSpeechDeliveryInstructions: String {
        SpeechTTSService.effectiveDeliveryInstructions(
            base: speechDeliveryInstructions,
            personality: djPersonality
        )
    }

    var djVoiceTriggerTime: TimeInterval? {
        guard let currentSong = playbackQueue.currentSong,
              djScript != nil,
              let lead = transitionLead(for: currentSong, estimatedSpeechDuration: djScriptEstimatedDuration) else {
            return nil
        }

        return max(0, currentSong.duration - lead)
    }

    var djVoiceTriggerCountdown: TimeInterval? {
        guard let triggerTime = djVoiceTriggerTime else {
            return nil
        }

        return max(0, triggerTime - playbackTime)
    }

    func requestAccessAndLoad() async {
        diagnostics = await provider.requestAccess()
        await loadLibrary()
    }

    func loadLibrary() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let snapshot = try await provider.loadLibrary()
            playlists = snapshot.playlists
            songsByPlaylistID = snapshot.songsByPlaylistID
            tracksByPlaylistID = snapshot.tracksByPlaylistID
            allSongCount = snapshot.allSongCount
            diagnostics = snapshot.diagnostics

            if let selectedPlaylist = playbackQueue.selectedPlaylist,
               let stillAvailable = playlists.first(where: { $0.id == selectedPlaylist.id }) {
                selectPlaylist(stillAvailable)
            } else if let firstPlaylist = playlists.first {
                selectPlaylist(firstPlaylist)
            } else {
                playbackQueue.clear()
            }
        } catch {
            resetLibraryState()
            diagnostics.lastErrorMessage = "Library request failed: \(error.localizedDescription)"
        }
    }

    func selectPlaylist(_ playlist: PlaylistSummary) {
        cancelCommentary(reason: "playlist_changed")
        commentaryCache.removeAll()
        clearBatchCommentaryCache()
        let songs = songsByPlaylistID[playlist.id] ?? []
        playbackQueue.selectPlaylist(playlist, songs: songs)
        diagnostics.lastErrorMessage = nil
        playbackError = nil
        queueResolutionIssue = nil
        playbackQueueDiagnostic = "Preparing \(playlist.name)…"
        playbackPreparationGeneration += 1
        refreshDJScriptForCurrentPair()
        let generation = playbackPreparationGeneration
        Task { await preparePlaybackQueue(startingAt: nil, generation: generation) }
    }

    func selectSong(_ song: SongSummary) {
        cancelCommentary(reason: "song_selected")
        playbackQueue.selectSong(song)
        playbackPreparationGeneration += 1
        refreshDJScriptForCurrentPair()
        let generation = playbackPreparationGeneration
        Task { await preparePlaybackQueue(startingAt: song, generation: generation) }
    }

    func jumpToSong(_ song: SongSummary) async {
        cancelCommentary(reason: "song_selected")
        playbackQueue.selectSong(song)
        playbackPreparationGeneration += 1
        refreshDJScriptForCurrentPair()
        let generation = playbackPreparationGeneration
        await preparePlaybackQueue(startingAt: song, generation: generation)

        guard generation == playbackPreparationGeneration else {
            return
        }
        await play()
    }

    func saveOpenRouterAPIKey() {
        let trimmedKey = openRouterAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            openRouterStatusMessage = "Paste an OpenRouter API key first"
            return
        }

        do {
            try openRouterKeyStore.save(trimmedKey)
            openRouterAPIKey = trimmedKey
            hasSavedOpenRouterAPIKey = true
            openRouterStatusMessage = "API key saved in iPhone Keychain"
        } catch {
            openRouterStatusMessage = "Could not save API key: \(error.localizedDescription)"
        }
    }

    func deleteOpenRouterAPIKey() {
        do {
            try openRouterKeyStore.delete()
            hasSavedOpenRouterAPIKey = false
            if let defaultAPIKey = openRouterKeyStore.loadDebugDefault() {
                openRouterAPIKey = defaultAPIKey
                openRouterStatusMessage = "Saved API key removed; using Debug default from .env"
            } else {
                openRouterAPIKey = ""
                openRouterStatusMessage = "API key removed"
            }
        } catch {
            openRouterStatusMessage = "Could not remove API key: \(error.localizedDescription)"
        }
    }

    func generateDJScriptWithOpenRouter(synchronizeWithPlayer: Bool = true) async {
        if isShufflePlaybackActive && synchronizeWithPlayer {
            guard let snapshot = actualPlaybackSnapshot(), snapshot.nextSong != nil else {
                playbackError = "Cannot identify the current and next songs in shuffle mode."
                return
            }
            syncPlaybackState()
            commentaryPreparationTask?.cancel()
            commentaryPreparationTask = nil
        }

        guard let currentSong = playbackQueue.currentSong,
              let nextSong = playbackQueue.nextSong else {
            playbackError = "Choose a current song with a next song first."
            return
        }

        let transitionKey = DJTransitionKey(currentSong: currentSong, nextSong: nextSong)
        let queueIndex = playbackQueue.currentIndex
        let personality = djPersonality
        let promptResolution = DJPersonalityPromptPolicy.resolve(profile: personality)
        lastDJPromptResolution = promptResolution
        logPromptResolution(promptResolution, transitionKey: transitionKey)

        guard promptResolution.shouldSpeak,
              let resolvedSystemPrompt = promptResolution.systemPrompt else {
            invalidateOpenRouterGeneration()
            playbackError = nil
            openRouterStatusMessage = "Personality policy chose silence for this transition"
            applyPreparedCommentary(
                nil,
                transitionKey: transitionKey,
                currentSong: currentSong,
                nextSong: nextSong,
                cacheStatus: "policy_silence"
            )
            return
        }

        let apiKey = openRouterAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            playbackError = "Add an OpenRouter API key in the Metadata tab first."
            return
        }

        let generationID = UUID()
        openRouterGenerationID = generationID
        isGeneratingDJScript = true
        playbackError = nil
        openRouterStatusMessage = "Generating with web search…"
        openRouterRequestPhase = .promptSent
        defer {
            if openRouterGenerationID == generationID {
                openRouterGenerationID = nil
                isGeneratingDJScript = false
            }
        }

        do {
            await Task.yield()
            guard openRouterGenerationID == generationID,
                  activeTransitionKey == transitionKey,
                  (!isShufflePlaybackActive || validateTransitionImmediately(transitionKey)) else {
                return
            }
            openRouterRequestPhase = .waitingForResponse

            let service = OpenRouterDJScriptService(
                apiKey: apiKey,
                model: openRouterModel,
                systemPrompt: resolvedSystemPrompt
            )
            let script = try await service.script(currentSong: currentSong, nextSong: nextSong)

            guard openRouterGenerationID == generationID,
                  activeTransitionKey == transitionKey,
                  (!isShufflePlaybackActive || validateTransitionImmediately(transitionKey)) else {
                return
            }

            commentaryCache[transitionKey] = script
            if playbackQueue.currentIndex == queueIndex {
                batchCommentaryCache.removeValue(forKey: queueIndex)
            }
            applyPreparedCommentary(
                script,
                transitionKey: transitionKey,
                currentSong: currentSong,
                nextSong: nextSong,
                cacheStatus: "openrouter_web"
            )
            openRouterRequestPhase = .generated
            openRouterStatusMessage = "Generated with OpenRouter + web search"
        } catch {
            guard openRouterGenerationID == generationID,
                  activeTransitionKey == transitionKey else {
                return
            }
            openRouterRequestPhase = .failed
            playbackError = "OpenRouter generation failed: \(error.localizedDescription)"
            openRouterStatusMessage = "Generation failed"
        }
    }

    func generateBatchDJScriptWithOpenRouter() async {
        guard !isGeneratingBatchDJScript else { return }
        guard !isShufflePlaybackActive else {
            batchGenerationStatus = "批量生成需要顺序播放模式"
            return
        }
        let queueSongs = playbackQueue.songs
        let ranges = DJCommentaryPrompt.batchSongRanges(songCount: queueSongs.count)
        guard !ranges.isEmpty else {
            batchGenerationStatus = "请先选择至少包含 2 首歌的播放列表"
            return
        }

        let apiKey = openRouterAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            batchGenerationStatus = "请先配置 OpenRouter API key"
            return
        }

        let profile = djPersonality
        let playlistID = playbackQueue.selectedPlaylist?.id
        let expectedScriptCount = ranges.reduce(0) { $0 + $1.count - 1 }
        let generationID = UUID()
        batchGenerationID = generationID
        isGeneratingBatchDJScript = true
        batchScriptsPreview = [:]
        batchPreviewSongs = queueSongs
        batchGenerationStatus = "准备生成 \(ranges.count) 批、\(expectedScriptCount) 段串场词…"
        defer {
            if batchGenerationID == generationID {
                batchGenerationID = nil
                isGeneratingBatchDJScript = false
            }
        }

        var completedBatchCount = 0
        var failedBatches: [String] = []
        for (batchOffset, range) in ranges.enumerated() {
            guard batchGenerationID == generationID else { return }
            guard !Task.isCancelled,
                  djPersonality == profile,
                  playbackQueue.selectedPlaylist?.id == playlistID,
                  playbackQueue.songs == queueSongs,
                  !isShufflePlaybackActive else {
                batchGenerationStatus = "播放列表、播放模式或性格已变化，剩余批次已取消"
                return
            }

            let songs = Array(queueSongs[range])
            let systemPrompt = DJCommentaryPrompt.batchSystem(profile: profile, songCount: songs.count)
            lastBatchSystemPrompt = systemPrompt
            batchGenerationStatus = "第 \(batchOffset + 1)/\(ranges.count) 批：正在请求并校验第 \(range.lowerBound + 1)–\(range.upperBound) 首的 \(songs.count - 1) 段台词…"

            do {
                let service = OpenRouterDJScriptService(
                    apiKey: apiKey,
                    model: openRouterModel,
                    systemPrompt: systemPrompt
                )
                let scripts = try await service.batchScripts(
                    songs: songs,
                    talkativeness: profile.talkativeness
                )

                guard batchGenerationID == generationID else { return }
                guard !Task.isCancelled,
                      djPersonality == profile,
                      playbackQueue.selectedPlaylist?.id == playlistID,
                      playbackQueue.songs == queueSongs,
                      !isShufflePlaybackActive else {
                    batchGenerationStatus = "播放列表、播放模式或性格已变化，本批结果未预存"
                    return
                }

                var entries: [Int: DJBatchCachedScript] = [:]
                for ordinal in 1..<songs.count {
                    guard let script = scripts[ordinal] else {
                        batchGenerationStatus = "第 \(batchOffset + 1) 批缺少第 \(ordinal) 段，剩余批次已取消"
                        return
                    }
                    let queueIndex = range.lowerBound + ordinal - 1
                    entries[queueIndex] = DJBatchCachedScript(
                        transitionKey: DJTransitionKey(
                            currentSong: songs[ordinal - 1],
                            nextSong: songs[ordinal]
                        ),
                        script: script
                    )
                }

                for (index, entry) in entries {
                    batchScriptsPreview[index + 1] = entry.script
                }
                batchCommentaryCache.merge(entries) { _, new in new }
                completedBatchCount += 1
                batchGenerationStatus = "第 \(batchOffset + 1)/\(ranges.count) 批已生成并预存；本次共 \(batchScriptsPreview.count)/\(expectedScriptCount) 段"

                applyCachedBatchScriptToCurrentPair()
            } catch {
                guard batchGenerationID == generationID else { return }
                failedBatches.append("第 \(batchOffset + 1) 批：\(error.localizedDescription)")
                batchGenerationStatus = "第 \(batchOffset + 1)/\(ranges.count) 批失败，继续下一批：\(error.localizedDescription)"
            }
        }

        batchGenerationStatus = failedBatches.isEmpty
            ? "全部 \(completedBatchCount) 批完成，已预存 \(batchScriptsPreview.count) 段（内存缓存）"
            : "已预存 \(batchScriptsPreview.count)/\(expectedScriptCount) 段；\(failedBatches.joined(separator: "；"))"
    }

    func setPrecisionFadeEnabled(_ enabled: Bool) {
        guard precisionFadeEnabled != enabled else {
            return
        }

        cancelCommentary(reason: "playback_backend_changed")
        precisionFadeEnabled = enabled
        if enabled {
            player.pause()
            precisionPlayer.stop()
        } else {
            precisionPlayer.stop()
            player.pause()
        }
        playbackStatus = enabled ? precisionPlayer.status : player.state.playbackStatus.displayName
        playbackTime = enabled ? precisionPlayer.playbackTime : (player.playbackTime.isFinite ? player.playbackTime : 0)
        playbackMode = enabled || player.state.shuffleMode != .songs ? "顺序播放" : "随机播放"
    }

    func setDJPersonalityLevel(_ level: DJTraitLevel, for axis: DJPersonalityAxis) {
        guard djPersonality.level(for: axis) != level else {
            return
        }

        var updatedPersonality = djPersonality
        updatedPersonality.setLevel(level, for: axis)
        djPersonality = updatedPersonality
        lastDJPromptResolution = nil
        commentaryCache.removeAll()
        clearBatchCommentaryCache()

        if let currentSong = playbackQueue.currentSong,
           let nextSong = playbackQueue.nextSong {
            let transitionKey = DJTransitionKey(currentSong: currentSong, nextSong: nextSong)
            supersedeCommentaryPreparation(
                with: transitionKey,
                currentSong: currentSong,
                nextSong: nextSong
            )
        } else {
            invalidatePendingCommentary(
                currentSong: playbackQueue.currentSong,
                reason: "dj_personality_changed"
            )
        }
    }

    func resetDJPersonality() {
        guard djPersonality != .default else {
            return
        }

        djPersonality = .default
        lastDJPromptResolution = nil
        commentaryCache.removeAll()
        clearBatchCommentaryCache()

        if let currentSong = playbackQueue.currentSong,
           let nextSong = playbackQueue.nextSong {
            supersedeCommentaryPreparation(
                with: DJTransitionKey(currentSong: currentSong, nextSong: nextSong),
                currentSong: currentSong,
                nextSong: nextSong
            )
        } else {
            invalidatePendingCommentary(
                currentSong: playbackQueue.currentSong,
                reason: "dj_personality_reset"
            )
        }
    }

    func play() async {
        playbackError = nil

        do {
            if player.queue.entries.isEmpty {
                playbackPreparationGeneration += 1
                await preparePlaybackQueue(startingAt: playbackQueue.currentSong, generation: playbackPreparationGeneration)
            }

            if precisionFadeEnabled {
                player.pause()
                try await preparePrecisionPlayback(startingAt: playbackQueue.currentSong)
                precisionPlayer.play()
                startPlaybackMonitor()
                syncPlaybackState()
                return
            }

            precisionPlayer.pause()
            try await player.play()
            playbackError = queueResolutionIssue
            startPlaybackMonitor()
            syncPlaybackState()
        } catch {
            let nsError = error as NSError
            playbackError = "Playback failed (\(nsError.domain) \(nsError.code)): \(error.localizedDescription)"
            syncPlaybackState()
        }
    }

    func pause() {
        cancelCommentary(reason: "playback_paused")
        if precisionFadeEnabled {
            precisionPlayer.pause()
            syncPlaybackState()
            return
        }

        player.pause()
        syncPlaybackState()
    }

    func skipToNext() async {
        cancelCommentary(reason: "song_skipped")
        if precisionFadeEnabled {
            precisionPlayer.skipToNext()
            syncPlaybackState()
            return
        }

        do {
            try await player.skipToNextEntry()
            syncPlaybackState()
        } catch {
            playbackError = "Could not skip to the next song: \(error.localizedDescription)"
        }
    }

    func skipToPrevious() async {
        cancelCommentary(reason: "song_skipped")
        if precisionFadeEnabled {
            precisionPlayer.skipToPrevious()
            syncPlaybackState()
            return
        }

        do {
            try await player.skipToPreviousEntry()
            syncPlaybackState()
        } catch {
            playbackError = "Could not skip to the previous song: \(error.localizedDescription)"
        }
    }

    func speakDJScript() async {
        guard let djScript,
              let transitionKey = djScriptPairKey else {
            playbackError = "Generate a DJ script before speaking it."
            return
        }

        await beginCommentaryPlayback(
            script: djScript,
            transitionKey: transitionKey,
            isAutomatic: false,
            fromBatch: djScriptFromBatch
        )
    }

    private func resetLibraryState() {
        cancelCommentary(reason: "library_reset")
        commentaryCache.removeAll()
        clearBatchCommentaryCache()
        playlists = []
        songsByPlaylistID = [:]
        tracksByPlaylistID = [:]
        allSongCount = 0
        playbackQueue.clear()
        diagnostics = ProviderDiagnostics.empty
        playbackError = nil
        queueResolutionIssue = nil
        playbackQueueDiagnostic = "Queue not prepared"
        playbackStatus = "Stopped"
        playbackTime = 0
        playbackQueueIndex = nil
        playbackMonitor?.cancel()
        player.stop()
        player.queue = ApplicationMusicPlayer.Queue()
        precisionPlayer.stop()
    }

    private func preparePrecisionPlayback(startingAt startSong: SongSummary?) async throws {
        try await precisionPlayer.prepare(songs: playbackQueue.songs, startingAt: startSong)
    }

    private func preparePlaybackQueue(startingAt startSong: SongSummary?, generation: Int) async {
        let summaries = playbackQueue.songs
        guard !summaries.isEmpty else {
            playbackQueueDiagnostic = "Playlist has no tracks"
            nativeQueueSongs = []
            player.queue = ApplicationMusicPlayer.Queue()
            syncPlaybackState()
            return
        }

        do {
            var request = MusicLibraryRequest<Song>()
            request.includeOnlyDownloadedContent = false
            request.limit = summaries.count
            request.filter(matching: \.id, memberOf: summaries.map { MusicItemID($0.id) })

            let response = try await request.response()
            guard generation == playbackPreparationGeneration else {
                return
            }
            let librarySongsByID = Dictionary(uniqueKeysWithValues: response.items.map { ($0.id.rawValue, $0) })
            var songsByPlaylistID = librarySongsByID
            let tracks = playbackQueue.selectedPlaylist.flatMap { tracksByPlaylistID[$0.id] } ?? []
            var playlistFallbackCount = 0
            var fallbackDetails: [String] = []

            // The playlist relationship already contains Song values for tracks
            // outside the personal library. Use those without a catalog API call.
            for (index, summary) in summaries.enumerated() where librarySongsByID[summary.id] == nil {
                guard tracks.indices.contains(index) else { continue }
                if case .song(let song) = tracks[index] {
                    songsByPlaylistID[summary.id] = song
                    playlistFallbackCount += 1
                    fallbackDetails.append(
                        "#\(index + 1) \(summary.title) | playlist Song ID: \(song.id.rawValue) | play parameters: \(song.playParameters == nil ? "missing" : "present")"
                    )
                }
            }
            let queueItems = summaries.compactMap { summary -> (summary: SongSummary, song: Song)? in
                guard let song = songsByPlaylistID[summary.id] else {
                    return nil
                }
                return (summary, song)
            }
            let missing = summaries.enumerated().filter { songsByPlaylistID[$0.element.id] == nil }
            let missingLines = missing.map { index, song in
                "#\(index + 1) \(song.title) — \(song.artist) | playlist ID: \(song.id) | no playable Song in playlist tracks"
            }
            playbackQueueDiagnostic = ([
                "Playlist tracks: \(summaries.count); library query returned: \(response.items.count); playlist fallback: \(playlistFallbackCount); queued: \(queueItems.count); missing: \(missing.count)"
            ] + fallbackDetails + missingLines).joined(separator: "\n")
            queueResolutionIssue = missing.isEmpty
                ? nil
                : "\(missing.count) playlist track(s) could not be resolved. See Metadata > Playback Debug."
            let playableSongs = queueItems.map(\.song)

            guard !playableSongs.isEmpty else {
                throw PlaybackError.noPlayableSongs
            }

            let startingSong = startSong.flatMap { songsByPlaylistID[$0.id] } ?? playableSongs.first
            if #available(iOS 18.0, *) {
                player.transition = .crossfade(duration: 4)
            }
            nativeQueueSongs = queueItems.map(\.summary)
            player.queue = ApplicationMusicPlayer.Queue(for: playableSongs, startingAt: startingSong)
            playbackError = queueResolutionIssue
            syncPlaybackState()
        } catch {
            queueResolutionIssue = nil
            let nsError = error as NSError
            playbackQueueDiagnostic = "Queue preparation failed (\(nsError.domain) \(nsError.code)): \(error.localizedDescription)"
            playbackError = "Could not prepare this playlist for playback: \(error.localizedDescription)"
        }
    }

    private func startPlaybackMonitor() {
        playbackMonitor?.cancel()
        playbackMonitor = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                self.syncPlaybackState()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func syncPlaybackState() {
        if precisionFadeEnabled {
            playbackStatus = precisionPlayer.status
            playbackTime = precisionPlayer.playbackTime
            playbackMode = "顺序播放"
        } else {
            playbackStatus = player.state.playbackStatus.displayName
            playbackTime = player.playbackTime.isFinite ? player.playbackTime : 0
            playbackMode = player.state.shuffleMode == .songs ? "随机播放" : "顺序播放"
        }

        if isShufflePlaybackActive && djScriptFromBatch {
            cancelCommentary(reason: "shuffle_mode_requires_pair_prompt")
        }

        guard let snapshot = actualPlaybackSnapshot() else {
            playbackQueueIndex = nil
            return
        }

        playbackQueueIndex = snapshot.index
        playbackQueue.synchronizePlayback(
            currentSong: snapshot.currentSong,
            nextSong: snapshot.nextSong,
            queueIndex: snapshot.index
        )
        refreshDJScriptForCurrentPair()
        triggerAutoDJIfNeeded(currentSong: snapshot.currentSong)
    }

    private func actualPlaybackSnapshot() -> (
        currentSong: SongSummary,
        nextSong: SongSummary?,
        index: Int
    )? {
        if precisionFadeEnabled {
            guard let index = precisionPlayer.currentIndex,
                  precisionPlayer.songs.indices.contains(index) else {
                return nil
            }

            let nextIndex = index + 1
            let nextSong = precisionPlayer.songs.indices.contains(nextIndex)
                ? precisionPlayer.songs[nextIndex]
                : nil
            return (precisionPlayer.songs[index], nextSong, index)
        }

        guard let currentEntry = player.queue.currentEntry else {
            return nil
        }

        let entries = Array(player.queue.entries)
        guard let index = entries.firstIndex(of: currentEntry) else {
            return nil
        }

        let preparedQueueIsUnchanged = entries.count == nativeQueueSongs.count
        let currentSong = (preparedQueueIsUnchanged && nativeQueueSongs.indices.contains(index) ? nativeQueueSongs[index] : nil)
            ?? songSummary(for: currentEntry)
        guard let currentSong else {
            return nil
        }

        let nextIndex = index + 1
        let nextSong: SongSummary?
        if entries.indices.contains(nextIndex) {
            nextSong = (preparedQueueIsUnchanged && nativeQueueSongs.indices.contains(nextIndex) ? nativeQueueSongs[nextIndex] : nil)
                ?? songSummary(for: entries[nextIndex])
        } else {
            nextSong = nil
        }

        return (currentSong, nextSong, index)
    }

    private func songSummary(for entry: MusicPlayer.Queue.Entry) -> SongSummary? {
        guard let item = entry.item else {
            return nil
        }

        switch item {
        case .song(let song):
            return SongSummary(
                id: song.id.rawValue,
                title: song.title,
                artist: song.artistName,
                album: song.albumTitle ?? "Unknown Album",
                duration: song.duration ?? 0,
                playbackStoreID: song.id.rawValue,
                isCloudItem: true
            )
        case .musicVideo:
            return nil
        @unknown default:
            return nil
        }
    }

    private func triggerAutoDJIfNeeded(currentSong: SongSummary) {
        guard let nextSong = playbackQueue.nextSong else {
            return
        }

        let transitionKey = DJTransitionKey(currentSong: currentSong, nextSong: nextSong)
        guard let djScript,
              djScriptPairKey == transitionKey,
              djScriptEstimatedDuration > 0,
              let transitionLead = transitionLead(for: currentSong, estimatedSpeechDuration: djScriptEstimatedDuration),
              currentSong.duration - playbackTime <= transitionLead,
              autoDJEnabled,
              playbackTime >= 0,
              currentSong.duration > playbackTime,
              spokenDJPairKey != transitionKey,
              commentaryPlaybackTask == nil,
              !isSpeakingDJScript else {
            return
        }

        let playbackID = UUID()
        let fromBatch = djScriptFromBatch
        commentaryPlaybackID = playbackID
        commentaryPlaybackTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            await self.beginCommentaryPlayback(
                script: djScript,
                transitionKey: transitionKey,
                isAutomatic: true,
                fromBatch: fromBatch
            )
            if self.commentaryPlaybackID == playbackID {
                self.commentaryPlaybackTask = nil
                self.commentaryPlaybackID = nil
            }
        }
    }

    private func beginCommentaryPlayback(
        script: String,
        transitionKey: DJTransitionKey,
        isAutomatic: Bool,
        fromBatch: Bool
    ) async {
        guard !(fromBatch && isShufflePlaybackActive) else {
            syncPlaybackState()
            return
        }
        guard validateTransitionImmediately(transitionKey) else {
            logCommentary(
                transitionKey: transitionKey,
                cacheStatus: commentaryCache[transitionKey] == nil ? "miss" : "hit",
                generationStatus: "prepared",
                playbackStatus: "skipped",
                skipReason: "transition_changed_before_playback"
            )
            syncPlaybackState()
            return
        }

        spokenDJPairKey = transitionKey
        playingTransitionKey = transitionKey
        let source = fromBatch ? "预存列表台词" : "单段生成台词"
        let transitionTitle = "\(playbackQueue.currentSong?.title ?? "当前歌曲") → \(playbackQueue.nextSong?.title ?? "下一首")"
        commentaryPlaybackStatus = "正在准备\(source)语音：\(transitionTitle)"
        logCommentary(
            transitionKey: transitionKey,
            cacheStatus: commentaryCache[transitionKey] == nil ? "miss" : "hit",
            generationStatus: "prepared",
            playbackStatus: isAutomatic ? "automatic_started" : "manual_started",
            skipReason: nil
        )

        let didSpeak: Bool
        if precisionFadeEnabled {
            didSpeak = await performPrecisionDJTransition(script: script, transitionKey: transitionKey)
        } else {
            didSpeak = await speakDJScriptText(script)
        }

        logCommentary(
            transitionKey: transitionKey,
            cacheStatus: "hit",
            generationStatus: "prepared",
            playbackStatus: didSpeak ? "completed" : "cancelled_or_failed",
            skipReason: didSpeak ? nil : "speech_did_not_complete"
        )
        if playingTransitionKey == transitionKey {
            commentaryPlaybackStatus = didSpeak
                ? "已播报\(source)：\(transitionTitle)"
                : "\(source)播报中断或失败：\(transitionTitle)"
            playingTransitionKey = nil
        }
    }

    private func performPrecisionDJTransition(
        script: String,
        transitionKey: DJTransitionKey
    ) async -> Bool {
        await precisionPlayer.duckMusic()
        guard !Task.isCancelled, validateTransitionImmediately(transitionKey) else {
            precisionPlayer.restoreVolumeImmediately()
            return false
        }

        let remainingCurrentSong = max(
            0,
            (playbackQueue.currentSong?.duration ?? 0) - precisionPlayer.playbackTime
        )
        precisionTransitionTask?.cancel()
        precisionTransitionTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            do {
                try await Task.sleep(nanoseconds: UInt64(remainingCurrentSong * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  self.validateTransitionImmediately(transitionKey) else {
                return
            }
            self.precisionPlayer.skipToNext()
            self.precisionPlayer.play()
            self.syncPlaybackState()
        }

        let didSpeak = await speakDJScriptText(script)
        await precisionPlayer.restoreMusicVolume()
        return didSpeak
    }

    private func validateTransitionImmediately(_ expectedKey: DJTransitionKey) -> Bool {
        guard let snapshot = actualPlaybackSnapshot(),
              let nextSong = snapshot.nextSong else {
            return false
        }

        return DJTransitionKey(
            currentSong: snapshot.currentSong,
            nextSong: nextSong
        ) == expectedKey
    }

    private func refreshDJScriptForCurrentPair() {
        guard let currentSong = playbackQueue.currentSong,
              let nextSong = playbackQueue.nextSong else {
            invalidatePendingCommentary(
                currentSong: playbackQueue.currentSong,
                reason: "upcoming_song_unavailable"
            )
            return
        }

        let transitionKey = DJTransitionKey(currentSong: currentSong, nextSong: nextSong)
        guard activeTransitionKey != transitionKey
                || (isShufflePlaybackActive && djScriptFromBatch) else {
            return
        }

        supersedeCommentaryPreparation(
            with: transitionKey,
            currentSong: currentSong,
            nextSong: nextSong
        )

        if !isShufflePlaybackActive,
           let cachedScript = cachedBatchScript(
               at: playbackQueue.currentIndex,
               transitionKey: transitionKey
           ) {
            applyPreparedCommentary(
                cachedScript,
                transitionKey: transitionKey,
                currentSong: currentSong,
                nextSong: nextSong,
                cacheStatus: "batch_hit"
            )
            return
        }

        if let cachedScript = commentaryCache[transitionKey] {
            applyPreparedCommentary(
                cachedScript,
                transitionKey: transitionKey,
                currentSong: currentSong,
                nextSong: nextSong,
                cacheStatus: "hit"
            )
            return
        }

        let generation = commentaryGeneration
        commentaryPreparationTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled else {
                return
            }

            guard generation == self.commentaryGeneration,
                  transitionKey == self.activeTransitionKey,
                  !Task.isCancelled else {
                self.logCommentary(
                    currentSong: currentSong,
                    nextSong: nextSong,
                    transitionKey: transitionKey,
                    cacheStatus: "miss",
                    generationStatus: "superseded",
                    playbackStatus: "not_started",
                    skipReason: "stale_generation_result"
                )
                return
            }

            await self.generateDJScriptWithOpenRouter(synchronizeWithPlayer: false)
            if generation == self.commentaryGeneration {
                self.commentaryPreparationTask = nil
            }
        }
    }

    private func cachedBatchScript(at index: Int, transitionKey: DJTransitionKey) -> String? {
        guard let cached = batchCommentaryCache[index],
              cached.transitionKey == transitionKey else {
            return nil
        }
        return cached.script
    }

    private func applyCachedBatchScriptToCurrentPair() {
        guard let currentSong = playbackQueue.currentSong,
              let nextSong = playbackQueue.nextSong else { return }
        let transitionKey = DJTransitionKey(currentSong: currentSong, nextSong: nextSong)
        guard activeTransitionKey == transitionKey,
              let cached = cachedBatchScript(
                  at: playbackQueue.currentIndex,
                  transitionKey: transitionKey
              ) else { return }

        invalidateOpenRouterGeneration()
        commentaryPreparationTask?.cancel()
        commentaryPreparationTask = nil
        applyPreparedCommentary(
            cached,
            transitionKey: transitionKey,
            currentSong: currentSong,
            nextSong: nextSong,
            cacheStatus: "batch_hit"
        )
    }

    private func clearBatchCommentaryCache() {
        let wasGenerating = isGeneratingBatchDJScript
        batchGenerationID = nil
        isGeneratingBatchDJScript = false
        batchCommentaryCache.removeAll()
        batchScriptsPreview = [:]
        batchPreviewSongs = []
        lastBatchSystemPrompt = nil
        batchGenerationStatus = wasGenerating
            ? "播放列表或性格已变化，批量生成已取消且预存已清空"
            : "尚无预存列表串场词"
    }

    private func supersedeCommentaryPreparation(
        with transitionKey: DJTransitionKey,
        currentSong: SongSummary,
        nextSong: SongSummary
    ) {
        invalidateOpenRouterGeneration()
        commentaryGeneration += 1
        commentaryPreparationTask?.cancel()
        commentaryPreparationTask = nil
        cancelSpeechPreparation()

        if let playingTransitionKey,
           playingTransitionKey.currentSong == transitionKey.currentSong,
           playingTransitionKey.nextSong != transitionKey.nextSong {
            commentaryPlaybackTask?.cancel()
            precisionTransitionTask?.cancel()
            ttsService.stop()
            precisionPlayer.restoreVolumeImmediately()
        }

        activeTransitionKey = transitionKey
        djScript = nil
        djScriptFromBatch = false
        djScriptEstimatedDuration = 0
        djScriptPairKey = nil
        spokenDJPairKey = nil
        logCommentary(
            currentSong: currentSong,
            nextSong: nextSong,
            transitionKey: transitionKey,
            cacheStatus: commentaryCache[transitionKey] == nil ? "miss" : "hit",
            generationStatus: "requested",
            playbackStatus: "pending",
            skipReason: nil
        )
    }

    private func applyPreparedCommentary(
        _ script: String?,
        transitionKey: DJTransitionKey,
        currentSong: SongSummary,
        nextSong: SongSummary,
        cacheStatus: String
    ) {
        djScript = script
        djScriptFromBatch = script != nil && cacheStatus == "batch_hit"
        djScriptEstimatedDuration = script.map(ttsService.estimatedDuration(for:)) ?? 0
        djScriptPairKey = script == nil ? nil : transitionKey
        cancelSpeechPreparation()
        if let script, autoDJEnabled {
            startSpeechPreparation(script, for: transitionKey)
        }
        logCommentary(
            currentSong: currentSong,
            nextSong: nextSong,
            transitionKey: transitionKey,
            cacheStatus: cacheStatus,
            generationStatus: script == nil ? "not_available" : "prepared",
            playbackStatus: script == nil ? "skipped" : "ready",
            skipReason: script == nil ? "intentional_no_prepared_commentary" : nil
        )
    }

    private func invalidatePendingCommentary(currentSong: SongSummary?, reason: String) {
        guard activeTransitionKey != nil || djScript != nil else {
            return
        }

        invalidateOpenRouterGeneration()
        commentaryGeneration += 1
        commentaryPreparationTask?.cancel()
        commentaryPreparationTask = nil
        cancelSpeechPreparation()
        if let currentSong,
           let playingTransitionKey,
           playingTransitionKey.currentSong == SongIdentity(currentSong) {
            commentaryPlaybackTask?.cancel()
            precisionTransitionTask?.cancel()
            ttsService.stop()
            precisionPlayer.restoreVolumeImmediately()
        }
        activeTransitionKey = nil
        djScript = nil
        djScriptFromBatch = false
        djScriptEstimatedDuration = 0
        djScriptPairKey = nil
        spokenDJPairKey = nil
        logCommentary(
            currentSong: currentSong,
            nextSong: nil,
            transitionKey: nil,
            cacheStatus: "not_checked",
            generationStatus: "invalidated",
            playbackStatus: "skipped",
            skipReason: reason
        )
    }

    private func transitionLead(for currentSong: SongSummary, estimatedSpeechDuration: TimeInterval) -> TimeInterval? {
        guard currentSong.duration > 0 else {
            return nil
        }

        return min(currentSong.duration, max(3, estimatedSpeechDuration * 0.7))
    }

    private func cancelSpeechPreparation() {
        speechPreparationID = nil
        speechDisplayID = nil
        speechPreparationTask?.cancel()
        speechPreparationTask = nil
        speechPreparedPairKey = nil
        speechPreparedScript = nil
        speechRequestPhase = .idle
    }

    private func refreshSpeechPreparationForSettingsChange(delayNanoseconds: UInt64 = 0) {
        guard !isSpeakingDJScript else { return }
        cancelSpeechPreparation()
        if autoDJEnabled, let script = djScript, let transitionKey = djScriptPairKey {
            djScriptEstimatedDuration = ttsService.estimatedDuration(for: script)
            startSpeechPreparation(script, for: transitionKey, delayNanoseconds: delayNanoseconds)
        }
    }

    private func startSpeechPreparation(
        _ script: String,
        for transitionKey: DJTransitionKey,
        delayNanoseconds: UInt64 = 0
    ) {
        let id = UUID()
        speechPreparationID = id
        speechDisplayID = id
        speechPreparedPairKey = transitionKey
        speechPreparedScript = script
        speechRequestPhase = .preparing
        let apiKey = openRouterAPIKey
        let personality = djPersonality
        speechPreparationTask = Task { @MainActor [weak self] in
            if delayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard let self else { throw CancellationError() }
            let prepared = try await self.ttsService.prepare(
                script,
                openRouterAPIKey: apiKey,
                personality: personality
            )
            try Task.checkCancellation()
            guard self.speechPreparationID == id else { throw CancellationError() }
            if let duration = prepared.duration {
                self.djScriptEstimatedDuration = duration
            }
            if self.speechDisplayID == id {
                self.speechRequestPhase = prepared.usesSystemVoice ? .fallbackReady : .ready
            }
            return prepared
        }
    }

    private func speakDJScriptText(_ text: String) async -> Bool {
        isSpeakingDJScript = true
        defer { isSpeakingDJScript = false }
        var displayID: UUID?

        do {
            playbackError = nil
            let prepared: SpeechPreparedAudio
            if speechPreparedPairKey == playingTransitionKey,
               speechPreparedScript == text,
               let speechPreparationTask,
               let speechDisplayID {
                displayID = speechDisplayID
                prepared = try await speechPreparationTask.value
            } else {
                displayID = UUID()
                speechDisplayID = displayID
                speechRequestPhase = .preparing
                prepared = try await ttsService.prepare(
                    text,
                    openRouterAPIKey: openRouterAPIKey,
                    personality: djPersonality
                )
            }
            try Task.checkCancellation()
            guard let playingTransitionKey,
                  djScriptPairKey == playingTransitionKey,
                  validateTransitionImmediately(playingTransitionKey) else {
                throw CancellationError()
            }
            if let displayID, speechDisplayID == displayID {
                speechRequestPhase = prepared.usesSystemVoice ? .fallbackPlaying : .playing
            }
            commentaryPlaybackStatus = prepared.usesSystemVoice
                ? "正在用系统语音播报串场词"
                : "正在播报串场词"
            try await ttsService.playPrepared(
                prepared, text: text, systemDuckingEnabled: !precisionFadeEnabled
            )
            try Task.checkCancellation()
            if let displayID, speechDisplayID == displayID {
                speechRequestPhase = .completed
            }
            return true
        } catch {
            if !(error is CancellationError), !Task.isCancelled {
                playbackError = "TTS failed: \(error.localizedDescription)"
                if let displayID, speechDisplayID == displayID {
                    speechRequestPhase = .failed
                }
            }
            return false
        }
    }

    private func cancelCommentary(reason: String) {
        let currentSong = playbackQueue.currentSong
        let nextSong = playbackQueue.nextSong
        let transitionKey = activeTransitionKey

        if playingTransitionKey != nil {
            commentaryPlaybackStatus = "串场词播报已停止"
        }

        invalidateOpenRouterGeneration()
        commentaryGeneration += 1
        commentaryPreparationTask?.cancel()
        commentaryPreparationTask = nil
        cancelSpeechPreparation()
        commentaryPlaybackTask?.cancel()
        commentaryPlaybackTask = nil
        commentaryPlaybackID = nil
        precisionTransitionTask?.cancel()
        precisionTransitionTask = nil
        ttsService.stop()
        precisionPlayer.restoreVolumeImmediately()
        activeTransitionKey = nil
        playingTransitionKey = nil
        djScript = nil
        djScriptFromBatch = false
        djScriptEstimatedDuration = 0
        djScriptPairKey = nil
        spokenDJPairKey = nil

        if transitionKey != nil || isSpeakingDJScript {
            logCommentary(
                currentSong: currentSong,
                nextSong: nextSong,
                transitionKey: transitionKey,
                cacheStatus: transitionKey.flatMap { commentaryCache[$0] } == nil ? "not_cached" : "hit",
                generationStatus: "cancelled",
                playbackStatus: "cancelled",
                skipReason: reason
            )
        }
    }

    private func invalidateOpenRouterGeneration() {
        guard openRouterGenerationID != nil || openRouterRequestPhase != .idle else {
            return
        }

        openRouterGenerationID = nil
        isGeneratingDJScript = false
        openRouterRequestPhase = .idle
        openRouterStatusMessage = hasOpenRouterAPIKey
            ? "Ready to generate for the current song pair"
            : "API key not saved"
    }

    private func logPromptResolution(
        _ resolution: DJPromptResolution,
        transitionKey: DJTransitionKey
    ) {
        let message = [
            "transition_key=\(transitionKey.description)",
            "personality_seed=\(resolution.seed)",
            "commentary_policy=\(resolution.shouldSpeak ? "speak" : "silence")",
            "personality_modules=\(resolution.shouldSpeak ? "all" : "none")"
        ].joined(separator: " ")
        logger.info("\(message, privacy: .public)")
    }

    private func logCommentary(
        transitionKey: DJTransitionKey?,
        cacheStatus: String,
        generationStatus: String,
        playbackStatus: String,
        skipReason: String?
    ) {
        logCommentary(
            currentSong: playbackQueue.currentSong,
            nextSong: playbackQueue.nextSong,
            transitionKey: transitionKey,
            cacheStatus: cacheStatus,
            generationStatus: generationStatus,
            playbackStatus: playbackStatus,
            skipReason: skipReason
        )
    }

    private func logCommentary(
        currentSong: SongSummary?,
        nextSong: SongSummary?,
        transitionKey: DJTransitionKey?,
        cacheStatus: String,
        generationStatus: String,
        playbackStatus: String,
        skipReason: String?
    ) {
        let message = [
            "current_song_id=\(currentSong?.id ?? "nil")",
            "next_song_id=\(nextSong?.id ?? "nil")",
            "transition_key=\(transitionKey?.description ?? "nil")",
            "commentary_cache_status=\(cacheStatus)",
            "commentary_generation_status=\(generationStatus)",
            "commentary_playback_status=\(playbackStatus)",
            "skip_reason=\(skipReason ?? "none")"
        ].joined(separator: " ")
        logger.info("\(message, privacy: .public)")
    }

    private enum PlaybackError: LocalizedError {
        case noPlayableSongs

        var errorDescription: String? {
            switch self {
            case .noPlayableSongs:
                "No playable Apple Music songs were returned for this playlist."
            }
        }
    }

}

private extension MusicPlayer.PlaybackStatus {
    var displayName: String {
        switch self {
        case .stopped:
            "Stopped"
        case .playing:
            "Playing"
        case .paused:
            "Paused"
        case .interrupted:
            "Interrupted"
        case .seekingForward:
            "Seeking forward"
        case .seekingBackward:
            "Seeking backward"
        @unknown default:
            "Unknown"
        }
    }
}
