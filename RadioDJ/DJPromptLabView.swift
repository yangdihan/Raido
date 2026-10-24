import SwiftUI

struct DJPromptLabView: View {
    @ObservedObject var viewModel: MediaLibraryViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                introduction
                radarCard
                controlsCard
                speechVoiceCard
                triggeringCard
                if MediaLibraryViewModel.listModeEnabled {
                    batchCard
                }
                promptCard
                if let report = viewModel.artistResearchReport {
                    artistResearchCard(report)
                } else if let error = viewModel.artistResearchError {
                    Label("Artist Research 请求失败：\(error)", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .textSelection(.enabled)
                        .promptLabCard()
                }
                if let resolution = viewModel.lastDJPromptResolution {
                    resolvedPromptCard(resolution)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var speechVoiceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Speech Voices")
                .font(.subheadline.weight(.semibold))

            Picker("TTS model", selection: Binding(
                get: { viewModel.selectedTTSModel },
                set: { viewModel.selectTTSModel($0) }
            )) {
                ForEach(SpeechTTSModel.allCases) { model in
                    Text(model.title).tag(model)
                }
            }
            voicePicker(
                title: "声音",
                voices: viewModel.speechVoiceOptions,
                selection: Binding(
                    get: { viewModel.selectedSpeechVoiceIdentifier },
                    set: { viewModel.selectSpeechVoice($0) }
                )
            )

            if viewModel.selectedTTSModel.supportsDeliveryInstructions {
                HStack {
                    Text("基础声音描述")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("恢复默认描述") {
                        viewModel.restoreDefaultSpeechDeliveryInstructions()
                    }
                    .font(.caption)
                    .disabled(viewModel.isUsingDefaultSpeechDeliveryInstructions)
                }

                TextField("播报风格与情绪", text: Binding(
                    get: { viewModel.speechDeliveryInstructions },
                    set: { viewModel.setSpeechDeliveryInstructions($0) }
                ), axis: .vertical)
                .lineLimit(3...6)
                .padding(10)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))

                Text("本次实际发送的声音 Prompt")
                    .font(.caption.weight(.semibold))
                Text(viewModel.effectiveSpeechDeliveryInstructions)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    .textSelection(.enabled)
            }

            Text("全部语音由 OpenRouter 生成。Gemini 的播报风格可引导情绪和节奏；选择会保存并用于之后的播报。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .promptLabCard()
    }

    private func voicePicker(
        title: String,
        voices: [SpeechVoiceOption],
        selection: Binding<String>
    ) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            if voices.isEmpty {
                Text("No available voices")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker(title, selection: selection) {
                    ForEach(voices) { voice in
                        Text(voice.menuTitle)
                            .tag(voice.identifier)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("DJ Prompt Lab", systemImage: "slider.horizontal.3")
                    .font(.headline)
                Spacer()
                Button("Reset") {
                    viewModel.resetDJPersonality()
                }
                .font(.subheadline)
                .disabled(viewModel.djPersonality == .default)
            }

            Text("每个转场单独生成台词；话量决定是否静默，播报时使用完整性格。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var radarCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Personality Radar")
                .font(.subheadline.weight(.semibold))

            DJPersonalityRadarChart(profile: viewModel.djPersonality)
                .frame(height: 310)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(radarAccessibilityLabel)
        }
        .promptLabCard()
    }

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Dimensions")
                .font(.subheadline.weight(.semibold))

            ForEach(DJPersonalityAxis.allCases) { axis in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(axis.displayName)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(currentLabel(for: axis))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Picker(axis.displayName, selection: levelBinding(for: axis)) {
                        ForEach(1...axis.levelCount, id: \.self) { level in
                            Text("\(level)").tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityValue("Level \(viewModel.djPersonality.level(for: axis)) of \(axis.levelCount)")

                    HStack {
                        Text(axis.lowLabel)
                        Spacer()
                        Text(axis.middleLabel)
                        Spacer()
                        Text(axis.highLabel)
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
            }

            Text("内容和态度各有三档，独立组合成九种风格。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .promptLabCard()
    }

    private var triggeringCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("话量播报概率")
                .font(.subheadline.weight(.semibold))

            ForEach(DJTraitLevel.allCases, id: \.rawValue) { level in
                let probability = DJPersonalityPromptPolicy.speakingProbability(for: level)
                HStack {
                    Text("话量 \(level.rawValue) 档\(level == viewModel.djPersonality.talkativeness ? "（当前）" : "")")
                    Spacer()
                    Text("播报 \(Int((probability * 100).rounded()))% · 静默 \(Int(((1 - probability) * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("合集主题（已识别时）")
                Spacer()
                Text("加入 \(DJPromptProbabilityLabel.percent(DJCollectionThemePolicy.inclusionProbability)) · 不加入 \(DJPromptProbabilityLabel.percent(1 - DJCollectionThemePolicy.inclusionProbability))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("Artist／Composer 介绍（切换对象时）")
                Spacer()
                Text("加入 \(DJPromptProbabilityLabel.percent(DJArtistFocusPolicy.introductionProbability))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("主要 Artist／Composer 简介（已缓存时）")
                Spacer()
                Text("加入 \(DJPromptProbabilityLabel.percent(DJArtistFocusPolicy.researchProbability))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text("性格维度中只有话量决定是否静默；合集主题与 Artist 介绍分别抽样。抽中介绍后，上一首和下一首各有 50% 概率被介绍。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .promptLabCard()
    }

    private var batchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Batch Scripts")
                .font(.subheadline.weight(.semibold))

            let songCount = viewModel.batchWindowSongCount
            let scriptCount = viewModel.batchPlannedScriptCount
            let target = DJCommentaryPrompt.targetCharacters(for: viewModel.djPersonality.talkativeness)
            Text("整张列表 \(songCount) 首，分 \(viewModel.batchPlannedBatchCount) 批（每批最多 5 首），生成 \(scriptCount) 段；每批台词总量目标为转场数 × \(target) 字，允许 ±20%，各段篇幅自由分配。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !viewModel.batchBoundaryOrdinals.isEmpty {
                let boundaries = viewModel.batchBoundaryOrdinals
                    .map { "\($0)→\($0 + 1)" }
                    .joined(separator: "、")
                Text("跨批次转场 \(boundaries) 使用单曲模式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task { await viewModel.generateBatchDJScriptWithOpenRouter() }
            } label: {
                Label(
                    viewModel.isGeneratingBatchDJScript ? "正在生成…" : "生成并预存列表串场词",
                    systemImage: "text.badge.plus"
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(!viewModel.canGenerateBatchDJScript)

            HStack(spacing: 8) {
                if viewModel.isGeneratingBatchDJScript {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(viewModel.batchGenerationStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("已生成 \(viewModel.batchScriptsPreview.count) 段；当前内存预存 \(viewModel.batchCachedScriptCount) 段。预存结果仅在本次 App 运行期间有效。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("这里仅预存文字。自动语音只在当前歌曲开始播放并确定下一首后，为当前转场准备一次。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Label(viewModel.currentDJScriptSourceDescription, systemImage: viewModel.djScriptFromBatch ? "tray.full.fill" : "music.note")
                .font(.caption)
            Text("最近播报：\(viewModel.commentaryPlaybackStatus)")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(viewModel.batchScriptsPreview.keys.sorted(), id: \.self) { ordinal in
                if let script = viewModel.batchScriptsPreview[ordinal],
                   viewModel.batchPreviewSongs.indices.contains(ordinal) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(ordinal). \(viewModel.batchPreviewSongs[ordinal - 1].title) → \(viewModel.batchPreviewSongs[ordinal].title)")
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Text(viewModel.batchPreviewIsCached(ordinal) ? "已预存" : "未预存 / 已覆盖")
                                .font(.caption2)
                                .foregroundStyle(viewModel.batchPreviewIsCached(ordinal) ? Color.green : Color.secondary)
                        }
                        Text(script)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                }
            }

            if let prompt = viewModel.lastBatchSystemPrompt {
                DisclosureGroup("最近一批使用的 System Prompt") {
                    Text(prompt)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .promptLabCard()
    }

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("All-modules Prompt Preview")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(profileCode)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let preview = viewModel.lastScriptPromptPreview {
                Text("最近一次实际请求：\(preview.source)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label(preview.collectionStatus, systemImage: "sparkles")
                    .font(.caption)
                Label(preview.artistStatus, systemImage: "music.mic")
                    .font(.caption)
                Text(preview.expandedLength ? "本次话量目标 ×\(DJCommentaryPrompt.pointOfThemeLengthMultiplier)（Artist／合集点题至少一项已加入）" : "本次话量使用基础目标")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let seed = preview.collectionSeed {
                    Text("合集主题抽样 seed \(seed)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let seed = preview.artistSeed {
                    Text("Artist／Composer 介绍抽样 seed \(seed)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("尚无实际请求；以下是当前性格的基础 prompt。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("System Prompt · 性格与输出规则")
                .font(.caption.weight(.semibold))
            Text(viewModel.lastScriptPromptPreview?.systemPrompt ?? viewModel.currentDJSystemPrompt)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 8)
                )

            Text("User Prompt · 歌曲信息与本次点题")
                .font(.caption.weight(.semibold))
            if let artistInstruction = viewModel.lastScriptPromptPreview?.artistInstruction {
                DisclosureGroup("本次已附加到 User Prompt 的介绍指令") {
                    Text(artistInstruction)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
            Text(
                viewModel.lastScriptPromptPreview?.userPrompt
                    ?? viewModel.currentDJUserPrompt
                    ?? "选定当前歌曲及下一首后显示。"
            )
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 8)
                )

            Text("实际请求展示分别发送给模型的 System 与 User Prompt；合集主题和 Artist 介绍各自抽样，抽中后追加到 User Prompt。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .promptLabCard()
    }

    private func artistResearchCard(_ report: DJArtistResearchReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Artist Research Return")
                .font(.subheadline.weight(.semibold))
            Text("\(report.context == nil ? "未采用" : "已采用") · \(report.decision) · HTTP \(report.httpStatus) · \(report.model)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(report.rawResponse)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 8)
                )
        }
        .promptLabCard()
    }

    private func resolvedPromptCard(_ resolution: DJPromptResolution) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近一次单曲静默抽样")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("seed \(resolution.seed)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if resolution.shouldSpeak {
                Label("本次单曲决定播报；合集主题和 Artist 介绍会在实际请求时另行抽样。", systemImage: "speaker.wave.2")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label("本次抽样为静默：不发送 API 请求，也不播报台词。", systemImage: "speaker.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .promptLabCard()
    }

    private var profileCode: String {
        DJPersonalityAxis.allCases
            .map { String(viewModel.djPersonality.level(for: $0)) }
            .joined(separator: "-")
    }

    private var radarAccessibilityLabel: String {
        DJPersonalityAxis.allCases
            .map { "\($0.displayName) \(viewModel.djPersonality.level(for: $0))" }
            .joined(separator: ", ")
    }

    private func currentLabel(for axis: DJPersonalityAxis) -> String {
        let level = viewModel.djPersonality.level(for: axis)
        if level == 1 { return axis.lowLabel }
        if level == axis.levelCount { return axis.highLabel }
        return axis.middleLabel
    }

    private func levelBinding(for axis: DJPersonalityAxis) -> Binding<Int> {
        Binding(
            get: { viewModel.djPersonality.level(for: axis) },
            set: { viewModel.setDJPersonalityLevel($0, for: axis) }
        )
    }
}

private struct DJPersonalityRadarChart: View {
    let profile: DJPersonalityProfile

    private let axes = DJPersonalityAxis.allCases

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let radius = min(geometry.size.width, geometry.size.height) / 2 - 48

            ZStack {
                ForEach(1...DJTraitLevel.allCases.count, id: \.self) { level in
                    polygonPath(
                        center: center,
                        radius: radius * CGFloat(level) / CGFloat(DJTraitLevel.allCases.count)
                    )
                        .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                }

                ForEach(Array(axes.enumerated()), id: \.element.id) { index, _ in
                    Path { path in
                        path.move(to: center)
                        path.addLine(to: point(index: index, radius: radius, center: center))
                    }
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                }

                personalityPath(center: center, radius: radius)
                    .fill(Color.accentColor.opacity(0.2))

                personalityPath(center: center, radius: radius)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineJoin: .round))

                ForEach(Array(axes.enumerated()), id: \.element.id) { index, axis in
                    let level = profile.level(for: axis)
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                        .position(
                            point(
                                index: index,
                                radius: radius * CGFloat(level) / CGFloat(axis.levelCount),
                                center: center
                            )
                        )

                    VStack(spacing: 1) {
                        Text(axis.displayName)
                            .font(.caption2.weight(.semibold))
                        Text("\(level)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .position(point(index: index, radius: radius + 31, center: center))
                }
            }
        }
    }

    private func polygonPath(center: CGPoint, radius: CGFloat) -> Path {
        Path { path in
            for index in axes.indices {
                let vertex = point(index: index, radius: radius, center: center)
                if index == axes.startIndex {
                    path.move(to: vertex)
                } else {
                    path.addLine(to: vertex)
                }
            }
            path.closeSubpath()
        }
    }

    private func personalityPath(center: CGPoint, radius: CGFloat) -> Path {
        Path { path in
            for index in axes.indices {
                let axis = axes[index]
                let scaledRadius = radius
                    * CGFloat(profile.level(for: axis))
                    / CGFloat(axis.levelCount)
                let vertex = point(index: index, radius: scaledRadius, center: center)
                if index == axes.startIndex {
                    path.move(to: vertex)
                } else {
                    path.addLine(to: vertex)
                }
            }
            path.closeSubpath()
        }
    }

    private func point(index: Int, radius: CGFloat, center: CGPoint) -> CGPoint {
        let angle = -Double.pi / 2 + Double(index) * 2 * Double.pi / Double(axes.count)
        return CGPoint(
            x: center.x + CGFloat(cos(angle)) * radius,
            y: center.y + CGFloat(sin(angle)) * radius
        )
    }
}

private extension View {
    func promptLabCard() -> some View {
        padding(16)
            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
