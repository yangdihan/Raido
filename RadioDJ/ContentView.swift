import SwiftUI

struct ContentView: View {
    @Environment(\.openURL) private var openURL
    @StateObject private var viewModel = MediaLibraryViewModel()

    var body: some View {
        appTabs
            .overlay {
                if viewModel.isLoading {
                    ProgressView()
                        .controlSize(.large)
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .task { await viewModel.loadLibrary() }
    }

    private var nowPlayingArea: some View {
        GeometryReader { geometry in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Now Playing")
                        .font(.headline)
                    HStack(spacing: 12) {
                        Label(viewModel.playbackDisplayStatus, systemImage: playbackStatusIcon)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Label(viewModel.playbackMode, systemImage: viewModel.playbackMode == "随机播放" ? "shuffle" : "arrow.down.to.line")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let currentSong = viewModel.playbackQueue.currentSong {
                        nowPlayingSong(label: "THIS SONG", song: currentSong, symbol: "music.note")

                        ProgressView(
                            value: min(viewModel.playbackTime, currentSong.duration),
                            total: max(currentSong.duration, 1)
                        )
                        HStack {
                            Text(formatDuration(viewModel.playbackTime))
                            Spacer()
                            Text(formatDuration(currentSong.duration))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    } else {
                        Label(
                            viewModel.isPlaybackActive
                                ? "正在识别当前歌曲"
                                : "请从 Library 选择艺术家或播放列表",
                            systemImage: "music.note.list"
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }

                    playbackControls

                    if let nextSong = viewModel.playbackQueue.nextSong {
                        nowPlayingSong(label: "NEXT", song: nextSong, symbol: "forward.fill")
                    }

                    Picker("播放顺序", selection: Binding(
                        get: { viewModel.isShufflePlaybackEnabled },
                        set: { viewModel.setShufflePlaybackEnabled($0) }
                    )) {
                        Text("顺序播放").tag(false)
                        Text("随机播放").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(!viewModel.canToggleShufflePlayback)

                    if MediaLibraryViewModel.listModeEnabled {
                        if viewModel.canToggleShufflePlayback && !viewModel.isShufflePlaybackEnabled {
                            Picker("串场词来源", selection: Binding(
                                get: { viewModel.selectedDJScriptMode },
                                set: { viewModel.setDJScriptMode($0) }
                            )) {
                                ForEach(DJScriptMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                        } else if viewModel.isShufflePlaybackEnabled {
                            Text("随机播放按当前歌曲对使用单曲模式；预存列表台词会保留，切回顺序播放后可继续使用。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Precision fade 使用顺序播放。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Text("列表台词内存缓存：\(viewModel.batchCachedScriptCount) 段")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Label(viewModel.collectionRecognitionLabel, systemImage: "sparkle.magnifyingglass")
                        Label(viewModel.collectionAPIStatusLabel, systemImage: "checkmark.bubble")
                        if let error = viewModel.collectionAnalysisError {
                            Text(error)
                                .textSelection(.enabled)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let description = viewModel.collectionSourceDescription {
                        DisclosureGroup(
                            viewModel.playbackQueue.selectedPlaylist?.id.hasPrefix("library-album:") == true
                                ? "Apple Music 专辑介绍"
                                : viewModel.collectionSourceIsAppleEditorial
                                ? "Apple Music 官方列表说明"
                                : "播放列表说明"
                        ) {
                            Text(description)
                                .font(.caption)
                                .textSelection(.enabled)
                        }
                        .font(.caption)
                    }
                    Toggle("Automatic DJ voice", isOn: $viewModel.autoDJEnabled)
                    commentaryArea

                    if let playbackError = viewModel.playbackError {
                        Label(playbackError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                .frame(width: max(0, geometry.size.width - 32), alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private var playbackControls: some View {
        HStack(spacing: 12) {
            Button {
                Task { await viewModel.skipToPrevious() }
            } label: {
                Image(systemName: "backward.fill")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.playbackQueue.songs.isEmpty)
            .accessibilityLabel("Previous song")

            Button {
                viewModel.togglePlayback()
            } label: {
                Image(systemName: viewModel.isPlaybackActive ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 52, height: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.playbackQueue.songs.isEmpty)
            .accessibilityLabel(viewModel.isPlaybackActive ? "Pause" : "Play")

            Button {
                Task { await viewModel.skipToNext() }
            } label: {
                Image(systemName: "forward.fill")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.playbackQueue.songs.isEmpty)
            .accessibilityLabel("Next song")
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var commentaryArea: some View {
        if viewModel.playbackQueue.nextSong != nil {
            Divider()
            if MediaLibraryViewModel.listModeEnabled {
                Label(
                    viewModel.currentBatchScriptIsAvailable ? "当前歌曲对有预存列表台词" : "当前歌曲对无预存列表台词",
                    systemImage: viewModel.currentBatchScriptIsAvailable ? "tray.full.fill" : "tray"
                )
                .font(.caption)
                .foregroundStyle(viewModel.currentBatchScriptIsAvailable ? Color.green : Color.secondary)
            }

            Label(
                viewModel.currentDJScriptSourceDescription,
                systemImage: MediaLibraryViewModel.listModeEnabled && viewModel.djScriptFromBatch
                    ? "tray.full.fill" : "music.note"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(MediaLibraryViewModel.listModeEnabled && viewModel.djScriptFromBatch
                ? Color.green : Color.secondary)

            Text("最近播报：\(viewModel.commentaryPlaybackStatus)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if viewModel.openRouterRequestPhase != .idle {
            Divider()
            openRouterRequestProgress
        }

        if viewModel.speechRequestPhase != .idle {
            Divider()
            speechRequestProgress
        }

        if let djScript = viewModel.djScript {
            if viewModel.openRouterRequestPhase == .idle {
                Divider()
            }

            HStack {
                Label(
                    viewModel.openRouterRequestPhase == .generated
                        ? "OpenRouter 台词 generated"
                        : "DJ script ready",
                    systemImage: "checkmark.circle.fill"
                )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                Spacer()
                Button {
                    Task { await viewModel.speakDJScript() }
                } label: {
                    Image(systemName: viewModel.isSpeakingDJScript ? "speaker.wave.3.fill" : "speaker.wave.2.fill")
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isSpeakingDJScript)
                .accessibilityLabel("Speak DJ script")
            }

            HStack(spacing: 12) {
                Label(formatDuration(viewModel.djScriptEstimatedDuration), systemImage: "waveform")
                if let triggerTime = viewModel.djVoiceTriggerTime {
                    Label("预计开播 \(formatDuration(triggerTime))", systemImage: "clock")
                }
                if let countdown = viewModel.djVoiceTriggerCountdown {
                    Label("倒计时 \(formatDuration(countdown))", systemImage: "timer")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

            Text(djScript)
                .font(.subheadline)
                .textSelection(.enabled)

            openRouterGenerateButton
        } else if viewModel.playbackQueue.nextSong != nil {
            Label(
                viewModel.isGeneratingDJScript
                    ? "Generating DJ script for this song pair"
                    : "No generated script for this song pair",
                systemImage: viewModel.isGeneratingDJScript ? "sparkles" : "questionmark.circle"
            )
                .font(.subheadline)
                .foregroundStyle(.secondary)

            openRouterGenerateButton
        }
    }

    private var openRouterRequestProgress: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("台词生成 · OpenRouter")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            requestStatusRow(
                title: "Prompt sent",
                state: .complete
            )

            requestStatusRow(
                title: "Waiting for response",
                state: responseStatusState
            )

            requestStatusRow(
                title: "台词 generated",
                state: generatedStatusState
            )
        }
        .accessibilityElement(children: .contain)
    }

    private var speechRequestProgress: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("语音生成与播放")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            requestStatusRow(title: "准备语音", state: speechGenerationStatusState)
            requestStatusRow(
                title: viewModel.speechRequestPhase == .fallbackReady || viewModel.speechRequestPhase == .fallbackPlaying
                    ? "系统语音已就绪（OpenRouter 失败或未配置）"
                    : "语音已就绪",
                state: speechReadyStatusState
            )
            requestStatusRow(title: "播放语音", state: speechPlaybackStatusState)
        }
        .accessibilityElement(children: .contain)
    }

    private var speechGenerationStatusState: RequestStatusRowState {
        switch viewModel.speechRequestPhase {
        case .preparing: .active
        case .failed: .failed
        case .idle: .pending
        case .ready, .fallbackReady, .playing, .fallbackPlaying, .completed: .complete
        }
    }

    private var speechReadyStatusState: RequestStatusRowState {
        switch viewModel.speechRequestPhase {
        case .ready, .fallbackReady, .playing, .fallbackPlaying, .completed: .complete
        case .failed: .failed
        case .idle, .preparing: .pending
        }
    }

    private var speechPlaybackStatusState: RequestStatusRowState {
        switch viewModel.speechRequestPhase {
        case .playing, .fallbackPlaying: .active
        case .completed: .complete
        case .failed: .failed
        case .idle, .preparing, .ready, .fallbackReady: .pending
        }
    }

    private var responseStatusState: RequestStatusRowState {
        switch viewModel.openRouterRequestPhase {
        case .waitingForResponse:
            return .active
        case .generated:
            return .complete
        case .failed:
            return .failed
        case .idle, .promptSent:
            return .pending
        }
    }

    private var generatedStatusState: RequestStatusRowState {
        switch viewModel.openRouterRequestPhase {
        case .generated:
            return .complete
        case .failed:
            return .failed
        case .idle, .promptSent, .waitingForResponse:
            return .pending
        }
    }

    @ViewBuilder
    private func requestStatusRow(title: String, state: RequestStatusRowState) -> some View {
        HStack(spacing: 8) {
            switch state {
            case .pending:
                Image(systemName: "circle")
                    .foregroundStyle(.tertiary)
            case .active:
                ProgressView()
                    .controlSize(.small)
            case .complete:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .failed:
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }

            Text(title)
                .font(.subheadline)
                .foregroundStyle(state == .pending ? .secondary : .primary)
        }
    }

    private var openRouterGenerateButton: some View {
        Button {
            Task { await viewModel.generateDJScriptWithOpenRouter() }
        } label: {
            Label(
                viewModel.isGeneratingDJScript
                    ? "Generating with web search…"
                    : (viewModel.djScript == nil ? "Generate with OpenRouter" : "Regenerate with OpenRouter"),
                systemImage: "sparkles"
            )
        }
        .buttonStyle(.borderedProminent)
        .disabled(viewModel.isGeneratingDJScript || viewModel.isGeneratingBatchDJScript || !viewModel.hasOpenRouterAPIKey)
    }

    private var appTabs: some View {
        TabView(selection: $viewModel.selectedTab) {
            libraryTab
                .tabItem { Label("Library", systemImage: "square.stack") }
                .tag(0)

            nowPlayingArea
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(1)

            DJPromptLabView(viewModel: viewModel)
                .tabItem { Label("Prompt", systemImage: "hexagon") }
                .tag(2)

            metadataTab
                .tabItem { Label("Metadata", systemImage: "info.circle") }
                .tag(3)
        }
    }

    private var libraryTab: some View {
        NavigationStack {
            List {
                if viewModel.librarySearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    NavigationLink(value: LibraryCategory.playlists) {
                        Label("Playlists", systemImage: "music.note.list")
                    }
                    NavigationLink(value: LibraryCategory.artists) {
                        Label("Artists", systemImage: "music.mic")
                    }
                } else {
                    if matchingAlbums.isEmpty && matchingPlaylists.isEmpty {
                        ContentUnavailableView.search(text: viewModel.librarySearchText)
                            .listRowBackground(Color.clear)
                    }

                    if !matchingAlbums.isEmpty {
                        Section("Albums") {
                            ForEach(matchingAlbums) { result in
                                NavigationLink(value: result.album) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(result.album.name)
                                            .foregroundStyle(.primary)
                                        Text(result.artistName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    if !matchingPlaylists.isEmpty {
                        Section("Playlists") {
                            ForEach(matchingPlaylists) { playlist in
                                NavigationLink(value: playlist) {
                                    collectionRow(playlist, symbol: "music.note.list")
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $viewModel.librarySearchText, prompt: "Search albums and playlists")
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: LibraryCategory.self) { category in
                switch category {
                case .artists:
                    collectionList(viewModel.artists, title: "Artists", symbol: "music.mic", opensAlbums: true)
                case .playlists:
                    collectionList(viewModel.playlists, title: "Playlists", symbol: "music.note.list")
                }
            }
            .navigationDestination(for: ArtistRoute.self) { route in
                collectionList(viewModel.albums(for: route.artist), title: route.artist.name, symbol: "square.stack")
            }
            .navigationDestination(for: PlaylistSummary.self) { playlist in
                queueTab(for: playlist)
                    .onAppear {
                        if viewModel.playbackQueue.selectedPlaylist?.id != playlist.id {
                            viewModel.selectPlaylist(playlist)
                        }
                    }
            }
        }
    }

    private var matchingAlbums: [AlbumSearchResult] {
        let query = viewModel.librarySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        return viewModel.artists.flatMap { artist in
            viewModel.albums(for: artist).compactMap { album in
                guard album.name.localizedStandardContains(query)
                    || artist.name.localizedStandardContains(query) else { return nil }
                return AlbumSearchResult(album: album, artistName: artist.name)
            }
        }
        .sorted {
            let order = $0.album.name.localizedCaseInsensitiveCompare($1.album.name)
            return order == .orderedSame
                ? $0.artistName.localizedCaseInsensitiveCompare($1.artistName) == .orderedAscending
                : order == .orderedAscending
        }
    }

    private var matchingPlaylists: [PlaylistSummary] {
        let query = viewModel.librarySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return viewModel.playlists.filter { $0.name.localizedStandardContains(query) }
    }

    private func collectionList(
        _ collections: [PlaylistSummary],
        title: String,
        symbol: String,
        opensAlbums: Bool = false
    ) -> some View {
        List {
            if collections.isEmpty {
                ContentUnavailableView(
                    "No \(title) Found",
                    systemImage: symbol,
                    description: Text("Connect Apple Music from the Metadata tab.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(collections) { collection in
                    if opensAlbums {
                        NavigationLink(value: ArtistRoute(artist: collection)) {
                            collectionRow(collection, symbol: symbol)
                        }
                    } else {
                        NavigationLink(value: collection) {
                            collectionRow(collection, symbol: symbol)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func collectionRow(_ collection: PlaylistSummary, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(collection.name)
                    .foregroundStyle(.primary)
                Text(collection.songCount.map { "\($0) songs" } ?? "点开加载曲目")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if collection == viewModel.playbackQueue.selectedPlaylist {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.tint)
            }
        }
    }

    private func queueTab(for selectedPlaylist: PlaylistSummary) -> some View {
        Group {
            if viewModel.playbackQueue.selectedPlaylist?.id != selectedPlaylist.id
                || viewModel.isCollectionLoading {
                ProgressView("正在加载曲目…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.playbackQueue.songs.isEmpty {
                ContentUnavailableView(
                    viewModel.playbackError == nil ? "合集没有曲目" : "无法加载曲目",
                    systemImage: "music.note.list",
                    description: Text(viewModel.playbackError ?? "此合集目前没有可显示的歌曲。")
                )
            } else {
                List {
                    Section {
                        ForEach(Array(viewModel.playbackQueue.songs.enumerated()), id: \.element.id) { index, song in
                            Button {
                                Task { await viewModel.jumpToSong(song) }
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Text("\(index + 1)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, alignment: .trailing)
                                    songRow(song)
                                    Spacer(minLength: 8)
                                    if song == viewModel.playbackQueue.currentSong {
                                        Image(systemName: viewModel.isPlaybackActive ? "speaker.wave.2.fill" : "play.fill")
                                            .foregroundStyle(.tint)
                                    } else if song == viewModel.playbackQueue.nextSong {
                                        Image(systemName: "forward.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(selectedPlaylist.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var metadataTab: some View {
        List {
            Section("Apple Music") {
                LabeledContent("Data Source", value: viewModel.activeProviderName)
                LabeledContent("Authorization", value: viewModel.diagnostics.authorizationStatus)
                LabeledContent("Subscription", value: viewModel.diagnostics.subscriptionStatus)
                LabeledContent("Playlists", value: "\(viewModel.playlists.count)")
                LabeledContent("Songs", value: viewModel.allSongCount.map(String.init) ?? "按需加载")

                Button {
                    Task { await viewModel.requestAccessAndLoad() }
                } label: {
                    Label("Connect Apple Music", systemImage: "person.crop.circle.badge.checkmark")
                }
                .disabled(viewModel.isLoading)

                Button {
                    Task { await viewModel.loadLibrary() }
                } label: {
                    Label("Refresh Library", systemImage: "arrow.clockwise")
                }
                .disabled(!viewModel.canLoadLibrary || viewModel.isLoading)
            }

            if viewModel.diagnostics.mediaPlayerAuthorizationStatus != nil {
                Section("MediaPlayer Diagnostic") {
                    LabeledContent("Authorization", value: viewModel.diagnostics.mediaPlayerAuthorizationStatus ?? "Unknown")
                    LabeledContent("Playlists", value: "\(viewModel.diagnostics.mediaPlayerPlaylistCount ?? 0)")
                    LabeledContent("Songs", value: "\(viewModel.diagnostics.mediaPlayerSongCount ?? 0)")
                }
            }

            Section("Playback Debug") {
                LabeledContent("Selection", value: viewModel.playbackQueue.selectedPlaylist?.name ?? "None")
                LabeledContent("Player", value: viewModel.playbackStatus)
                LabeledContent("Queue Index", value: viewModel.playbackQueueIndex.map(String.init) ?? "--")
                Text(viewModel.playbackSyncDiagnostic)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Text(viewModel.playbackQueueDiagnostic)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                LabeledContent(
                    "Position",
                    value: "\(formatDuration(viewModel.playbackTime)) / \(formatDuration(viewModel.playbackQueue.currentSong?.duration ?? 0))"
                )
                songDebugRows(title: "Current", song: viewModel.playbackQueue.currentSong)
                songDebugRows(title: "Next", song: viewModel.playbackQueue.nextSong)
            }

            Section("Experimental Playback") {
                Toggle(
                    "Precision fade playback",
                    isOn: Binding(
                        get: { viewModel.precisionFadeEnabled },
                        set: { viewModel.setPrecisionFadeEnabled($0) }
                    )
                )
                Text("Uses the legacy Apple Music application player for direct volume control. Turn it off if a track does not expose a catalog store ID.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("OpenRouter") {
                SecureField("API key", text: $viewModel.openRouterAPIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                LabeledContent("Preferred model", value: viewModel.openRouterModel)
                LabeledContent("Fallback model", value: OpenRouterDJScriptService.fallbackModel)
                LabeledContent("Web Search", value: "Enabled (auto)")
                LabeledContent("Key Source", value: viewModel.openRouterKeySourceDescription)

                HStack {
                    Button {
                        viewModel.saveOpenRouterAPIKey()
                    } label: {
                        Label("Save Key", systemImage: "key.fill")
                    }
                    .disabled(!viewModel.hasOpenRouterAPIKey)

                    Spacer()

                    Button(role: .destructive) {
                        viewModel.deleteOpenRouterAPIKey()
                    } label: {
                        Label("Clear Saved", systemImage: "trash")
                    }
                    .disabled(!viewModel.hasSavedOpenRouterAPIKey)
                }

                Text(viewModel.openRouterStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("A key saved here is stored in this iPhone's Keychain and overrides the Debug .env default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("DJ Voice · OpenRouter") {
                Picker("TTS model", selection: Binding(
                    get: { viewModel.selectedTTSModel },
                    set: { viewModel.selectTTSModel($0) }
                )) {
                    ForEach(SpeechTTSModel.allCases) { model in
                        Text(model.title).tag(model)
                    }
                }

                Picker("Voice", selection: Binding(
                    get: { viewModel.selectedSpeechVoiceIdentifier },
                    set: { viewModel.selectSpeechVoice($0) }
                )) {
                    ForEach(viewModel.speechVoiceOptions) { voice in
                        Text(voice.menuTitle).tag(voice.identifier)
                    }
                }

                if viewModel.selectedTTSModel.supportsDeliveryInstructions {
                    TextField("播报风格与情绪", text: Binding(
                        get: { viewModel.speechDeliveryInstructions },
                        set: { viewModel.setSpeechDeliveryInstructions($0) }
                    ), axis: .vertical)
                    .lineLimit(3...6)

                    Text("播报风格通过 OpenRouter 的 instructions 参数传给 Gemini，可引导情绪、语气与节奏；音高和沙哑程度仍取决于实际生成效果。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("当前默认：Gemini 3.8 Flash · Gacrux · PCM。自动播报会提前生成语音，倒计时使用生成后的实际音频时长；OpenRouter 失败时改用 iPhone 系统语音。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let message = viewModel.diagnostics.lastErrorMessage {
                Section("Library Error") {
                    Text(message)
                        .foregroundStyle(.red)

                    if let recoverySuggestion = viewModel.diagnostics.recoverySuggestion {
                        Text(recoverySuggestion)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Button {
                            openMusicApp()
                        } label: {
                            Label("Open Music", systemImage: "music.note")
                        }
                    }
                }
            }
        }
    }

    private var playbackStatusIcon: String {
        switch viewModel.playbackDisplayStatus {
        case "Playing": "speaker.wave.2.fill"
        case "Paused": "pause.fill"
        default: "stop.fill"
        }
    }

    @ViewBuilder
    private func nowPlayingSong(label: String, song: SongSummary, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(song.title)
                    .font(.headline)
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        guard duration.isFinite, duration > 0 else {
            return "--:--"
        }

        let totalSeconds = Int(duration.rounded())
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    private func openMusicApp() {
        guard let url = URL(string: "music://") else {
            return
        }

        openURL(url)
    }

    @ViewBuilder
    private func songDebugRows(title: String, song: SongSummary?) -> some View {
        if let song {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("\(title) Title", value: song.title)
                LabeledContent("\(title) Artist", value: song.artist)
                LabeledContent("\(title) Duration", value: formatDuration(song.duration))
                LabeledContent("\(title) Song ID", value: song.id)
            }
        } else {
            LabeledContent(title, value: "None")
        }
    }

    private func songRow(_ song: SongSummary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(song.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Text(formatDuration(song.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(song.artist)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(song.album)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 3)
    }
}

private enum LibraryCategory: Hashable {
    case artists
    case playlists
}

private struct ArtistRoute: Hashable {
    let artist: PlaylistSummary
}

private struct AlbumSearchResult: Identifiable {
    let album: PlaylistSummary
    let artistName: String

    var id: String { album.id }
}

private enum RequestStatusRowState: Equatable {
    case pending
    case active
    case complete
    case failed
}
