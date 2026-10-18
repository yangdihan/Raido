import Foundation

enum DJTraitLevel: Int, CaseIterable, Codable, Hashable {
    case one = 1
    case two = 2
    case three = 3
}

enum DJPersonalityAxis: String, CaseIterable, Codable, Identifiable {
    case talkativeness
    case knowledgeDensity
    case humorEdge

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .talkativeness: "话量"
        case .knowledgeDensity: "知识量"
        case .humorEdge: "幽默感"
        }
    }

    var lowLabel: String {
        switch self {
        case .talkativeness: "惜字如金"
        case .knowledgeDensity: "听感联想"
        case .humorEdge: "严肃疏离"
        }
    }

    var highLabel: String {
        switch self {
        case .talkativeness: "尽兴展开"
        case .knowledgeDensity: "学院派"
        case .humorEdge: "黑色辛辣"
        }
    }
}

struct DJPersonalityProfile: Codable, Equatable, Hashable {
    var talkativeness: DJTraitLevel
    var knowledgeDensity: DJTraitLevel
    var humorEdge: DJTraitLevel

    /// Preserves the current 250-character prompt with a balanced personality.
    static let `default` = DJPersonalityProfile(
        talkativeness: .two,
        knowledgeDensity: .two,
        humorEdge: .two
    )

    func level(for axis: DJPersonalityAxis) -> DJTraitLevel {
        switch axis {
        case .talkativeness: talkativeness
        case .knowledgeDensity: knowledgeDensity
        case .humorEdge: humorEdge
        }
    }

    mutating func setLevel(_ level: DJTraitLevel, for axis: DJPersonalityAxis) {
        switch axis {
        case .talkativeness: talkativeness = level
        case .knowledgeDensity: knowledgeDensity = level
        case .humorEdge: humorEdge = level
        }
    }
}

enum DJPersonalityPromptFragments {
    static func talkativeness(_ level: DJTraitLevel) -> String {
        switch level {
        case .one:
            "极简输出：最终台词写约 150 个字符，允许 130–170 个字符，只用 2 句。省略铺垫和背景，只保留一个最有价值的观察或最重要的知识，无所谓歌曲间的关联"
        case .two:
            "标准输出：最终台词写约 250 个字符，允许 230–270 个字符，用 3–4 句围绕一个角度完整展开。"
        case .three:
            "长篇输出：最终台词写约 350 个字符，允许 300–400 个字符，用 6 句充分展开。加入具体细节、层次变化和完整过渡；绝不靠重复、客套话或虚构事实凑字数。"
        }
    }

    static func knowledgeDensity(_ level: DJTraitLevel, humorEdge: DJTraitLevel) -> String {
        switch level {
        case .one:
            return "听感模式：以能直接听见的声音、节奏和表演效果为起点，表达主观感受；不要主动讲音乐史、人物生平、发行年份、创作轶事或制作背景。可多使用比喻、意象或跨领域联想，但不为修辞扭曲事实。"
        case .two:
            return "知识朋友模式：加入一处经过核实、普通听众可能不知道的具体音乐事实、八卦绯闻，并用日常语言说明它为什么值得听。"
        case .three:
            return "学院派模式：让专业音乐分析成为内容核心。在篇幅允许时使用两至三处经核实的具体信息，优先讨论结构、和声、节奏、音色、制作技术、流派谱系或音乐史脉络，并准确解释术语。"
        }
    }

    static func humorEdge(_ level: DJTraitLevel) -> String {
        switch level {
        case .one: "严肃直述模式：保持客观距离，语气沉静克制，不直接称呼“你”或使用“我们”。完全不使用笑话、调侃、讽刺、反讽或包袱；紧贴可听见的音乐细节和两首歌的直接差异，以准确的音乐术语命名具体元素，尽可能不使用修辞。"
        case .two: "机智模式：自然加入一处轻松、友善的机智观察或温和调侃，点到即止；不要把结尾强行写成笑话。"
        case .three: "辛辣模式：至少加入一处鲜明的讽刺、毒舌或深夜黑色幽默，可以冒犯；展现出较强主体性和个人观点。"
        }
    }
}
