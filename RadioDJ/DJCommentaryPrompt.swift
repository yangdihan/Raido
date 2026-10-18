import Foundation

enum DJCommentaryPrompt {
    static let maxBatchSongCount = 5

    private static let systemTemplate = """
    {taskDescription}

    **要求**

    - 你热爱音乐，有自己的音乐见解，但不刻意炫耀知识。
    - 不要编造音乐人的经历、创作动机、歌曲含义、合作关系或历史轶事；对不确定的信息宁可不提。
    - 不要把主观音乐解读描述为艺术家已经证实的创作意图。
    - 不要机械罗列歌名、歌手、专辑和年份。每次选择一个最值得讲的角度自然展开。
    - 优先寻找上一首歌与下一首歌之间有趣的联系；如果没有值得一提的联系，不要强行建立联系，可以只谈下一首歌或分享一处音乐观察。

    **你的性格**

    {knowledgeDensity}
    {humorEdge}

    **输出**
    
    {talkativeness}
    - 使用自然、流畅、适合口头朗读的中文。
    - 歌名、歌手名、乐队名、专辑名及其他音乐作品名称必须保留原始语言和原始拼写。
    - 不要输出 Markdown、标题、项目符号、舞台指示、来源、URL、引用标记或任何不应被 TTS 朗读的内容。
    {responseFormat}
    """

    static var system: String {
        system(profile: .default)
    }

    static func system(
        profile: DJPersonalityProfile,
        including axes: [DJPersonalityAxis] = DJPersonalityAxis.allCases
    ) -> String {
        render(
            profile: profile,
            including: axes,
            taskDescription: "你正在陪用户听音乐。你的任务是在当前歌曲尾声总结点评、并introduce下一首。",
            responseFormat: "- 只输出最终串场词，不要解释你的创作过程。"
        )
    }

    static func batchSystem(profile: DJPersonalityProfile, songCount: Int) -> String {
        let scriptCount = songCount - 1
        let target = targetCharacters(for: profile.talkativeness)
        let totalRange = batchCharacterRange(songCount: songCount, talkativeness: profile.talkativeness)
        return render(
            profile: profile,
            including: DJPersonalityAxis.allCases.filter { $0 != .talkativeness },
            taskDescription: "你正在陪用户按顺序听一组音乐。请为每一对相邻歌曲分别写一段在前一首尾声播报、介绍后一首的中文串场词。",
            responseFormat: """
            - 必须为全部 \(scriptCount) 个相邻转场各生成一段台词；本次批量模式没有概率静默，不能省略任何转场。
            - \(scriptCount) 段台词的 value 总长度目标约为 \(scriptCount * target) 个字符，允许 \(totalRange.lowerBound)–\(totalRange.upperBound) 个字符。各段可按内容需要自由分配篇幅，只需每段非空；JSON 键和 JSON 语法标点不计入台词长度。
            - 只输出一个合法 JSON 对象，键必须恰好是字符串 "1" 到 "\(scriptCount)"；键 i 对应第 i 首到第 i+1 首。每个 value 必须是可直接朗读的纯文本串场词，不要输出解释、代码围栏或其他字段。
            """
        )
    }

    static func targetCharacters(for level: DJTraitLevel) -> Int {
        switch level {
        case .one: 150
        case .two: 250
        case .three: 400
        }
    }

    static func characterRange(for level: DJTraitLevel) -> ClosedRange<Int> {
        switch level {
        case .one: 130...170
        case .two: 230...270
        case .three: 360...420
        }
    }

    static func batchCharacterRange(songCount: Int, talkativeness: DJTraitLevel) -> ClosedRange<Int> {
        let totalTarget = max(0, songCount - 1) * targetCharacters(for: talkativeness)
        let allowance = totalTarget / 5
        return (totalTarget - allowance)...(totalTarget + allowance)
    }

    static func batchSongRanges(songCount: Int) -> [Range<Int>] {
        stride(from: 0, to: songCount, by: maxBatchSongCount).compactMap { start in
            let end = min(start + maxBatchSongCount, songCount)
            return end - start >= 2 ? start..<end : nil
        }
    }

    private static func render(
        profile: DJPersonalityProfile,
        including axes: [DJPersonalityAxis],
        taskDescription: String,
        responseFormat: String
    ) -> String {
        func includes(_ axis: DJPersonalityAxis) -> Bool {
            axes.contains { $0.rawValue == axis.rawValue }
        }

        let slots = [
            "{taskDescription}": taskDescription,
            "{responseFormat}": responseFormat,
            "{talkativeness}": includes(.talkativeness) ? DJPersonalityPromptFragments.talkativeness(profile.talkativeness) : "",
            "{knowledgeDensity}": includes(.knowledgeDensity) ? DJPersonalityPromptFragments.knowledgeDensity(profile.knowledgeDensity, humorEdge: profile.humorEdge) : "",
            "{humorEdge}": includes(.humorEdge) ? DJPersonalityPromptFragments.humorEdge(profile.humorEdge) : ""
        ]

        let resolved = slots.reduce(systemTemplate) { prompt, slot in
            prompt.replacingOccurrences(of: slot.key, with: slot.value)
        }
        return resolved.replacingOccurrences(
            of: #"\n[ \t]*\n(?:[ \t]*\n)+"#,
            with: "\n\n",
            options: .regularExpression
        )
    }

    static func pairUserMessage(currentSong: SongSummary, nextSong: SongSummary) -> String {
        return """
        请只针对当前歌曲和下一首歌曲生成一段中文串场词。
        this_song = (song: \(currentSong.title), artist: \(currentSong.artist), album: \(currentSong.album))
        next_song = (song: \(nextSong.title), artist: \(nextSong.artist), album: \(nextSong.album))

        在当前歌曲尾声自然引出下一首。只选这个转场最值得讲的联系或观察；没有可靠联系时，不要强行建立联系。

        在提及具体音乐事实前，请使用联网搜索核实。联网搜索只用于事实核验；最终台词中不要输出来源、URL、引用标记或 Markdown。严格遵守系统提示中这位 DJ 的性格和输出长度。
        """
    }

    static func batchUserMessage(songs: [SongSummary]) -> String {
        let scriptCount = songs.count - 1
        return """
        请为下面按播放顺序排列的 \(songs.count) 首歌生成 \(scriptCount) 段串场词。
        曲目列表 list[(song, artist, album)]：
        \(songList(songs))

        JSON 键 "1" 对应第 1→2 首，依此类推，键 "\(scriptCount)" 对应第 \(scriptCount)→\(songs.count) 首。每段只选择该转场最值得讲的角度，结合先前曲目的上下文，但不要逐首复述。各段之间不要复用开头、句式、核心比喻、事实、笑话、固定口头禅或结尾；不要仅用同义词改写前一段的信息。
        在提及具体音乐事实前，请使用联网搜索核实；若无法核实，就只描述可以直接听见的内容。最终只输出系统提示要求的 JSON 对象。
        """
    }

    private static func songList(_ songs: [SongSummary]) -> String {
        songs.enumerated().map { index, song in
            "\(index + 1). (song: \(song.title), artist: \(song.artist), album: \(song.album))"
        }.joined(separator: "\n")
    }
}

struct DJPromptResolution {
    let profile: DJPersonalityProfile
    let seed: UInt64
    let shouldSpeak: Bool
    let systemPrompt: String?
}

enum DJPersonalityPromptPolicy {
    static func speakingProbability(for talkativeness: DJTraitLevel) -> Double {
        switch talkativeness {
        case .one: 0.75
        case .two: 0.90
        case .three: 1.00
        }
    }

    /// Only talkativeness determines whether a single transition is spoken.
    /// Supplying a seed makes the decision reproducible for tests.
    static func resolve(
        profile: DJPersonalityProfile,
        seed: UInt64 = UInt64.random(in: UInt64.min...UInt64.max)
    ) -> DJPromptResolution {
        var generator = DJSeededRandomNumberGenerator(seed: seed)
        let talkativenessRoll = generator.nextUnitInterval()
        let shouldSpeak = talkativenessRoll < speakingProbability(for: profile.talkativeness)

        guard shouldSpeak else {
            return DJPromptResolution(
                profile: profile,
                seed: seed,
                shouldSpeak: false,
                systemPrompt: nil
            )
        }

        return DJPromptResolution(
            profile: profile,
            seed: seed,
            shouldSpeak: true,
            systemPrompt: DJCommentaryPrompt.system(profile: profile)
        )
    }
}

enum DJCollectionThemePolicy {
    /// A fresh seed is supplied for each new script request. The decision is made
    /// before building the prompt, so the model never receives a probability rule.
    static func shouldInclude(seed: UInt64) -> Bool {
        var generator = DJSeededRandomNumberGenerator(seed: seed)
        return generator.nextUnitInterval() < 0.62
    }
}

private struct DJSeededRandomNumberGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }

    mutating func nextUnitInterval() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}
