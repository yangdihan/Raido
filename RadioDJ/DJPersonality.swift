import Foundation

enum DJTraitLevel: Int, CaseIterable, Codable, Hashable {
    case one = 1
    case two = 2
    case three = 3
}

enum DJStyleLevel: Int, CaseIterable, Codable, Hashable {
    case one = 1
    case two = 2
    case three = 3
}

enum DJPersonalityAxis: String, CaseIterable, Codable, Identifiable {
    case talkativeness
    case content
    case attitude

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .talkativeness: "话量"
        case .content: "内容"
        case .attitude: "态度"
        }
    }

    var lowLabel: String {
        switch self {
        case .talkativeness: "寡言"
        case .content: "技术流"
        case .attitude: "严肃"
        }
    }

    var highLabel: String {
        switch self {
        case .talkativeness: "话痨"
        case .content: "哲人王"
        case .attitude: "幽默"
        }
    }

    var middleLabel: String {
        switch self {
        case .talkativeness: "适中"
        case .content: "适中"
        case .attitude: "适中"
        }
    }

    var levelCount: Int {
        self == .talkativeness ? DJTraitLevel.allCases.count : DJStyleLevel.allCases.count
    }
}

struct DJPersonalityProfile: Codable, Equatable, Hashable {
    var talkativeness: DJTraitLevel
    var content: DJStyleLevel
    var attitude: DJStyleLevel

    /// Medium settings across all three axes.
    static let `default` = DJPersonalityProfile(
        talkativeness: .two,
        content: .two,
        attitude: .two
    )

    func level(for axis: DJPersonalityAxis) -> Int {
        switch axis {
        case .talkativeness: talkativeness.rawValue
        case .content: content.rawValue
        case .attitude: attitude.rawValue
        }
    }

    mutating func setLevel(_ level: Int, for axis: DJPersonalityAxis) {
        switch axis {
        case .talkativeness:
            if let value = DJTraitLevel(rawValue: level) { talkativeness = value }
        case .content:
            if let value = DJStyleLevel(rawValue: level) { content = value }
        case .attitude:
            if let value = DJStyleLevel(rawValue: level) { attitude = value }
        }
    }
}

enum DJPersonalityPromptFragments {
    static func talkativeness(_ level: DJTraitLevel, expandedLength: Bool = false) -> String {
        let target = DJCommentaryPrompt.targetCharacters(for: level, expandedLength: expandedLength)
        let range = DJCommentaryPrompt.characterRange(for: level, expandedLength: expandedLength)
        let length = "最终台词写约 \(target) 个字符，允许 \(range.lowerBound)–\(range.upperBound) 个字符"
        switch level {
        case .one:
            if expandedLength {
                return "扩展极简输出：\(length)，用 3–4 句。围绕本次点题与下一首歌展开，避免无关铺垫。"
            }
            return "极简输出：\(length)，只用 2-3 句。介绍最有价值的观察或最重要的知识，无所谓曲目间的关联"
        case .two:
            return "标准输出：\(length)，用 \(expandedLength ? "5–6" : "3–4") 句围绕两三个角度完整展开。"
        case .three:
            return "长篇输出：\(length)，用 \(expandedLength ? "8–10" : "6") 句充分展开。加入具体细节、层次变化和完整过渡；绝不靠重复、客套话或虚构事实凑字数。"
        }
    }

    static func content(_ level: DJStyleLevel) -> String {
        switch level {
        case .one:
            "技术流：以音乐本身的可核实细节为内容核心，讲解结构、和声、节奏、歌词格律、音色、乐器、制作技术、流派谱系、音乐史；优先选择一两处最相关、最有价值的知识，并用听众易懂的话解释其听感意义。"
        case .two:
            "均衡模式：从歌曲的一处有趣的、常被津津乐道的fact入手，必要时科普乐理知识。同时谈及创作背景、作者承认、受众公认的创作意图、经典传唱的歌词片段等。但不要 go deep，也不要扩展太多，只做介绍。"
        case .three:
            "哲思流：从可听见的声音、节奏、表演、歌词出发，谈它唤起的情愫、集体记忆、历史，也可转聊生命、哲学思潮。可适当使用意象、比喻、联想。可引经据典，也可结合近期互新闻、互联网话题、meme等。"
        }
    }

    static func attitude(_ level: DJStyleLevel) -> String {
        switch level {
        case .one: "严肃模式：语气沉静克制；不使用笑话、调侃、讽刺；不讨论artist八卦绯闻轶事；用词精准达意、prefer使用jargon。"
        case .two: "温情模式：语气亲和、在解析歌曲和歌手时富有感情，关心听众的情感体验，时常使用互动式沟通；可偶尔讨论artist八卦绯闻轶事；"
        case .three: "幽默模式：自然加入轻松、友善的机智观察、温和调侃、锐评；偶尔可以冒犯或脏话；展现出较强主体性和个人观点；乐于调侃artist八卦绯闻轶事；"
        }
    }
}
