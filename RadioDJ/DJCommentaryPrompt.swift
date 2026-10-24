import Foundation

enum DJContextPromptSection {
    enum Kind {
        case playlist, album, creator
    }

    static func make(_ kind: Kind, information: String) -> String {
        let introduction: String
        switch kind {
        case .playlist:
            introduction = "以上曲目转场串词中，也请结合以下信息，自然加入关于当前 playlist 的介绍"
        case .album:
            introduction = "以上曲目转场串词中，也请结合以下信息，自然加入关于当前 album 的介绍"
        case .creator:
            introduction = "以上曲目转场串词中，也请结合以下信息，自然加入关于当前音乐人的介绍"
        }
        let details = information.trimmingCharacters(in: .whitespacesAndNewlines)
        return introduction + "\n" + (kind == .creator ? withoutLinks(details) : details)
    }

    static func creatorInformation(_ subject: DJIntroductionSubject, songPosition: String) -> String {
        ""
    }

    private static func withoutLinks(_ text: String) -> String {
        let withoutSourceLines = text.replacingOccurrences(
            of: #"(?im)(?:^|[；。])\s*(?:资料来源|参考来源|来源|Sources?|References?)[:：][^\n]*"#,
            with: "",
            options: .regularExpression
        )
        let markdownLinks = withoutSourceLines.replacingOccurrences(
            of: #"\[([^\]]+)\]\((?:https?://|www\.)[^\s)]+\)"#,
            with: "$1",
            options: [.regularExpression, .caseInsensitive]
        )
        return markdownLinks.replacingOccurrences(
            of: #"\b(?:https?://|www\.)[^\s，；、。)\]}>]+|(?<![\p{L}\p{N}@])(?:[a-z0-9-]+\.)+(?:com|org|net|edu|gov|io|music|cn|co|uk|de|fr|jp)(?:/[^\s，；、。)\]}>]*)?"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
    }
}

enum DJCommentaryPrompt {
    static let maxBatchSongCount = 5
    static let pointOfThemeLengthMultiplier = 1.618

    private static let systemTemplate = """
    {taskDescription}

    **要求**

    - 你热爱音乐，有自己的音乐见解，但不刻意炫耀知识。
    -在提及具体音乐事实前，请使用联网搜索核实。不要编造音乐人的经历、创作动机、歌曲含义、合作关系或历史轶事；对不确定的信息宁可不提。
    - 不要把主观音乐解读描述为艺术家已经证实的创作意图。
    - 不要机械罗列歌名、歌手、专辑和年份。每次选择一个最值得讲的角度自然展开。
    -寻找关于歌曲的fun fact，流传甚广的歌词、在其他文艺作品中被引用、向其他作品的致敬等，都可一提。
    -寻找上一首歌与下一首歌之间有趣的联系；如果没有值得一提的联系，不要强行建立联系，可以只谈下一首歌或分享一处音乐观察。

    **你的性格**

    {content}
    {attitude}

    **输出**
    
    {talkativeness}
    - 使用自然、流畅、适合口头朗读的中文。
    - 歌名、歌手名、乐队名、专辑名及其他音乐作品名称必须保留原始语言和原始拼写。
    - 不要输出 Markdown、标题、项目符号、舞台指示、来源、URL、引用标记或任何不应被朗读的内容。
    {responseFormat}
    """

    static var system: String {
        system(profile: .default)
    }

    static func system(
        profile: DJPersonalityProfile,
        expandedLength: Bool = false,
        including axes: [DJPersonalityAxis] = DJPersonalityAxis.allCases
    ) -> String {
        render(
            profile: profile,
            expandedLength: expandedLength,
            including: axes,
            taskDescription: "你正在陪用户听音乐。你的任务是在当前歌曲尾声总结点评、并introduce下一首。",
            responseFormat: "- 只输出最终串场词，不要解释你的创作过程。"
        )
    }

    static func batchSystem(profile: DJPersonalityProfile, songCount: Int, expandedLength: Bool = false) -> String {
        let scriptCount = songCount - 1
        let target = targetCharacters(for: profile.talkativeness, expandedLength: expandedLength)
        let totalRange = batchCharacterRange(songCount: songCount, talkativeness: profile.talkativeness, expandedLength: expandedLength)
        return render(
            profile: profile,
            expandedLength: expandedLength,
            including: DJPersonalityAxis.allCases.filter { $0 != .talkativeness },
            taskDescription: "你正在陪用户按顺序听一组音乐。请为每一对相邻歌曲分别写一段在前一首尾声播报、介绍后一首的中文串场词。",
            responseFormat: """
            - 必须为全部 \(scriptCount) 个相邻转场各生成一段台词；本次批量模式没有概率静默，不能省略任何转场。
            - \(scriptCount) 段台词的 value 总长度目标约为 \(scriptCount * target) 个字符，允许 \(totalRange.lowerBound)–\(totalRange.upperBound) 个字符。各段可按内容需要自由分配篇幅，只需每段非空；JSON 键和 JSON 语法标点不计入台词长度。
            - 只输出一个合法 JSON 对象，键必须恰好是字符串 "1" 到 "\(scriptCount)"；键 i 对应第 i 首到第 i+1 首。每个 value 必须是可直接朗读的纯文本串场词，不要输出解释、代码围栏或其他字段。
            """
        )
    }

    static func targetCharacters(for level: DJTraitLevel, expandedLength: Bool = false) -> Int {
        let base = switch level {
        case .one: 150
        case .two: 250
        case .three: 350
        }
        return scaledCharacters(base, expandedLength: expandedLength)
    }

    static func characterRange(for level: DJTraitLevel, expandedLength: Bool = false) -> ClosedRange<Int> {
        let base = switch level {
        case .one: 130...170
        case .two: 230...270
        case .three: 300...400
        }
        return scaledCharacters(base.lowerBound, expandedLength: expandedLength)...scaledCharacters(base.upperBound, expandedLength: expandedLength)
    }

    static func batchCharacterRange(songCount: Int, talkativeness: DJTraitLevel, expandedLength: Bool = false) -> ClosedRange<Int> {
        let totalTarget = max(0, songCount - 1) * targetCharacters(for: talkativeness)
        let allowance = totalTarget / 5
        return scaledCharacters(totalTarget - allowance, expandedLength: expandedLength)...scaledCharacters(totalTarget + allowance, expandedLength: expandedLength)
    }

    private static func scaledCharacters(_ base: Int, expandedLength: Bool) -> Int {
        expandedLength ? Int((Double(base) * pointOfThemeLengthMultiplier).rounded()) : base
    }

    static func batchSongRanges(songCount: Int) -> [Range<Int>] {
        stride(from: 0, to: songCount, by: maxBatchSongCount).compactMap { start in
            let end = min(start + maxBatchSongCount, songCount)
            return end - start >= 2 ? start..<end : nil
        }
    }

    private static func render(
        profile: DJPersonalityProfile,
        expandedLength: Bool,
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
            "{talkativeness}": includes(.talkativeness) ? DJPersonalityPromptFragments.talkativeness(profile.talkativeness, expandedLength: expandedLength) : "",
            "{content}": includes(.content) ? DJPersonalityPromptFragments.content(profile.content) : "",
            "{attitude}": includes(.attitude) ? DJPersonalityPromptFragments.attitude(profile.attitude) : ""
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
        this_song = \(songMetadata(currentSong))
        next_song = \(songMetadata(nextSong))

        在当前歌曲尾声自然引出下一首。只选这个转场最值得讲的联系或观察；没有可靠联系时，不要强行建立联系。

        """
    }

    static func batchUserMessage(songs: [SongSummary]) -> String {
        let scriptCount = songs.count - 1
        return """
        请为下面按播放顺序排列的 \(songs.count) 首歌生成 \(scriptCount) 段串场词。
        曲目列表 list[(song, artist, composer, genres, album)]：
        \(songList(songs))

        JSON 键 "1" 对应第 1→2 首，依此类推，键 "\(scriptCount)" 对应第 \(scriptCount)→\(songs.count) 首。每段只选择该转场最值得讲的角度，结合先前曲目的上下文，但不要逐首复述。各段之间不要复用开头、句式、核心比喻、事实、笑话、固定口头禅或结尾；不要仅用同义词改写前一段的信息。
        """
    }

    static func appendingPreviousScript(_ previousScript: String?, to userPrompt: String) -> String {
        guard let previousScript = previousScript?.trimmingCharacters(in: .whitespacesAndNewlines),
              !previousScript.isEmpty else { return userPrompt }
        return userPrompt + "\n\n请避免生成与以下内容重复的信息：\(previousScript)"
    }

    private static func songList(_ songs: [SongSummary]) -> String {
        songs.enumerated().map { index, song in
            "\(index + 1). \(songMetadata(song))"
        }.joined(separator: "\n")
    }

    private static func songMetadata(_ song: SongSummary) -> String {
        let composer = song.composer?.trimmingCharacters(in: .whitespacesAndNewlines)
        let genres = song.genres.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return "(song: \(song.title), artist: \(song.artist), composer: \(composer.flatMap { $0.isEmpty ? nil : $0 } ?? "未提供"), genres: \(genres.isEmpty ? "未提供" : genres.joined(separator: "、")), album: \(song.album))"
    }
}

struct DJIntroductionSubject: Equatable {
    let name: String
    let isComposer: Bool

    var roleName: String { isComposer ? "Composer" : "Artist" }
}

enum DJComposerFocusPolicy {
    static let dominantShare = 0.75

    static func isComposerLed(_ song: SongSummary) -> Bool {
        let genres = song.genres.map(SongMetadataNormalizer.normalize)
        let classicalTerms = ["classical", "古典", "opera", "chamber music", "symphony", "orchestral", "baroque", "romantic era"]
        if genres.contains(where: { genre in classicalTerms.contains(where: genre.contains) }) { return true }

        let text = SongMetadataNormalizer.normalize(song.album + " " + song.title)
        let scoreTerms = ["motion picture score", "original score", "film score", "movie score", "电视原声配乐", "电影配乐", "影视配乐", "原声配乐"]
        if scoreTerms.contains(where: text.contains) { return true }

        let soundtrackGenres = ["soundtrack", "film music", "电影原声", "影视原声", "配乐"]
        return song.composer?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            && genres.contains(where: { genre in soundtrackGenres.contains(where: genre.contains) })
    }

    static func subject(for song: SongSummary) -> DJIntroductionSubject? {
        let name = isComposerLed(song) ? song.composer : song.artist
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, trimmed.lowercased() != "unknown artist" else { return nil }
        return DJIntroductionSubject(name: trimmed, isComposer: isComposerLed(song))
    }

    static func dominantSubject(in songs: [SongSummary]) -> DJIntroductionSubject? {
        guard songs.count >= 2 else { return nil }
        let artist = dominantName(in: songs, isComposer: false)
        let composer = dominantName(in: songs, isComposer: true)
        let composerLedShare = Double(songs.filter(isComposerLed).count) / Double(songs.count)
        if composerLedShare >= 0.5, let composer {
            return DJIntroductionSubject(name: composer, isComposer: true)
        }
        if let artist {
            return DJIntroductionSubject(name: artist, isComposer: false)
        }
        return composer.map { DJIntroductionSubject(name: $0, isComposer: true) }
    }

    static func matches(_ subject: DJIntroductionSubject, song: SongSummary) -> Bool {
        let name = subject.isComposer ? song.composer : song.artist
        return SongMetadataNormalizer.normalize(name ?? "") == SongMetadataNormalizer.normalize(subject.name)
    }

    private static func dominantName(in songs: [SongSummary], isComposer: Bool) -> String? {
        let names = songs.compactMap { song -> String? in
            let trimmed = (isComposer ? song.composer : song.artist)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let trimmed, !trimmed.isEmpty else { return nil }
            let normalized = SongMetadataNormalizer.normalize(trimmed)
            let placeholders = ["unknown artist", "various artists", "various composers", "群星", "未知艺人", "未知作曲家"]
            guard !placeholders.contains(normalized) else { return nil }
            return trimmed
        }
        let grouped = Dictionary(grouping: names, by: SongMetadataNormalizer.normalize)
        guard let largest = grouped.values.max(by: { $0.count < $1.count }),
              Double(largest.count) / Double(songs.count) >= dominantShare else { return nil }
        return largest[0]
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
        case .two: 1.00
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
    static let inclusionProbability = 0.382

    /// A fresh seed is supplied for each new script request. The decision is made
    /// before building the prompt, so the model never receives a probability rule.
    static func shouldInclude(seed: UInt64) -> Bool {
        var generator = DJSeededRandomNumberGenerator(seed: seed)
        return generator.nextUnitInterval() < inclusionProbability
    }
}

enum DJPromptProbabilityLabel {
    static func percent(_ probability: Double) -> String {
        (probability * 100).formatted(.number.precision(.fractionLength(0...2))) + "%"
    }
}

enum DJArtistFocusPolicy {
    static let introductionProbability = 0.618
    static let researchProbability = 0.382

    static func shouldInclude(seed: UInt64, hasResearch: Bool) -> Bool {
        var generator = DJSeededRandomNumberGenerator(seed: seed)
        return generator.nextUnitInterval() < (hasResearch ? researchProbability : introductionProbability)
    }

    static func shouldIntroducePreviousSong(seed: UInt64) -> Bool {
        var generator = DJSeededRandomNumberGenerator(seed: seed)
        _ = generator.nextUnitInterval() // The first draw decides whether to include an introduction.
        return generator.nextUnitInterval() < 0.5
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
