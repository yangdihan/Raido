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
    case conversationalWarmth
    case rhetoricalAssociation

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .talkativeness: "话量"
        case .knowledgeDensity: "知识密度"
        case .humorEdge: "幽默锋度"
        case .conversationalWarmth: "交流温度"
        case .rhetoricalAssociation: "修辞联想"
        }
    }

    var lowLabel: String {
        switch self {
        case .talkativeness: "惜字如金"
        case .knowledgeDensity: "直觉听感"
        case .humorEdge: "严肃克制"
        case .conversationalWarmth: "冷静疏离"
        case .rhetoricalAssociation: "精准直述"
        }
    }

    var highLabel: String {
        switch self {
        case .talkativeness: "尽兴展开"
        case .knowledgeDensity: "学院派"
        case .humorEdge: "黑色辛辣"
        case .conversationalWarmth: "热烈亲近"
        case .rhetoricalAssociation: "比喻飞扬"
        }
    }
}

struct DJPersonalityProfile: Codable, Equatable, Hashable {
    var talkativeness: DJTraitLevel
    var knowledgeDensity: DJTraitLevel
    var humorEdge: DJTraitLevel
    var conversationalWarmth: DJTraitLevel
    var rhetoricalAssociation: DJTraitLevel

    /// Preserves the current 250-character prompt with a balanced personality.
    static let `default` = DJPersonalityProfile(
        talkativeness: .two,
        knowledgeDensity: .two,
        humorEdge: .two,
        conversationalWarmth: .two,
        rhetoricalAssociation: .two
    )

    func level(for axis: DJPersonalityAxis) -> DJTraitLevel {
        switch axis {
        case .talkativeness: talkativeness
        case .knowledgeDensity: knowledgeDensity
        case .humorEdge: humorEdge
        case .conversationalWarmth: conversationalWarmth
        case .rhetoricalAssociation: rhetoricalAssociation
        }
    }

    mutating func setLevel(_ level: DJTraitLevel, for axis: DJPersonalityAxis) {
        switch axis {
        case .talkativeness: talkativeness = level
        case .knowledgeDensity: knowledgeDensity = level
        case .humorEdge: humorEdge = level
        case .conversationalWarmth: conversationalWarmth = level
        case .rhetoricalAssociation: rhetoricalAssociation = level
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
            "长篇输出：最终台词写约 400 个字符，允许 360–420 个字符，用 6 句充分展开。加入具体细节、层次变化和完整过渡；绝不靠重复、客套话或虚构事实凑字数。"
        }
    }

    static func knowledgeDensity(_ level: DJTraitLevel) -> String {
        switch level {
        case .one: "听感模式：只描述耳朵能直接听见的声音、节奏、情绪和表演效果。不要主动讲音乐史、人物生平、发行年份、创作轶事或制作背景。"
        case .two: "知识朋友模式：加入一处经过核实、普通听众可能不知道的具体音乐事实，并立刻用日常语言说明它为什么值得听。可聊八卦绯闻"
        case .three: "学院派模式：让专业音乐分析成为内容核心。在篇幅允许时使用两至三处经核实的具体信息，优先讨论结构、和声、节奏、音色、制作技术、流派谱系或音乐史脉络，并准确解释术语。"
        }
    }

    static func humorEdge(_ level: DJTraitLevel) -> String {
        switch level {
        case .one: "严肃模式：完全不使用笑话、调侃、讽刺、反讽或包袱。吸引力只能来自准确观察和清晰判断。"
        case .two: "机智模式：自然加入一处轻松、友善的机智观察或温和调侃，点到即止；不要把结尾强行写成笑话。"
        case .three: "辛辣模式：至少加入一处鲜明的讽刺、毒舌或深夜黑色幽默，可以冒犯，矛头只对准作品姿态、流派套路和文化现象"
        }
    }

    static func conversationalWarmth(_ level: DJTraitLevel) -> String {
        switch level {
        case .one: "冷静策展人模式：保持客观距离，语气沉静克制，不直接称呼“你”或使用“我们”；采用从容、完整、留有呼吸感的句子。"
        case .two: "身边同伴模式：像坐在旁边一起听歌的朋友，自然松弛、友好坦率，可以偶尔称呼“你”，但不过分熟络或亢奋。"
        case .three: "自我意识强烈：可编一个自己的故事，与该音乐相关"
        }
    }

    static func rhetoricalAssociation(_ level: DJTraitLevel) -> String {
        switch level {
        case .one: "精准直述模式：就事论事，紧贴可听见的音乐细节和两首歌的直接差异，使用准确的音乐专业术语（jargon）命名具体元素。禁止比喻、拟人和跨领域类比。"
        case .two: "分析加修辞模式：以事实和音乐分析为骨架，最多使用一处容易理解且确实有帮助的比喻；联系可以涉及风格、背景、情绪或时代，但不要喧宾夺主。"
        case .three: "修辞驱动模式：用一个鲜明的核心比喻组织整段串场，并至少再使用一处拟人、意象或跨界文化类比。联想可以大胆意外，但必须贴切、可理解，不得为了漂亮说法扭曲事实，结尾要落回下一首歌。"
        }
    }
}
