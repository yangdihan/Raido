# Radio DJ 当前架构与 Prompt 数据来源

本文描述当前 iOS App 的实际运行路径，依据仓库中的 Swift 源码整理。图中 **变量** 指运行时取值；“可填写”特指用户能在 App 界面直接修改的输入。`{...}` 是源码中的模板槽位，并不是界面上的文本框。

## 1. 总体流程

```mermaid
flowchart TD
    U[用户：选择歌单或专辑、歌曲、播放方式、DJ 设置] --> UI[SwiftUI：ContentView / DJPromptLabView]
    MK[Apple Music 曲库、合集说明与歌曲元数据] --> P[NativeMusicKitProvider]
    P -->|合集、曲目、说明、权限状态| VM[MediaLibraryViewModel：状态与流程编排]
    UI -->|操作与设置| VM
    VM -->|准备队列、控制播放、读取当前与下一首| PLAYER[ApplicationMusicPlayer]
    PLAYER -->|当前曲目、下一首、播放进度| VM
    VM -->|选定合集连续播放至少 15 秒后| CA[合集分析请求]
    VM -->|识别合集主导 Artist / Composer 后| AR[音乐人研究请求]
    CA -->|专辑分析才启用| SEARCH[OpenRouter web_search：网页资料]
    AR --> SEARCH
    SEARCH -.检索结果.-> CA
    SEARCH -.检索结果.-> AR
    CA -->|可采用的主题与事实，内存中保存| CONTEXT[可选背景资料]
    AR -->|可采用的 biography，内存中缓存| CONTEXT
    VM -->|当前与下一首稳定 5 秒后| POLICY[静默决策、缓存检查、上下文抽样]
    CONTEXT --> POLICY
    POLICY -->|应生成| PROMPT[DJCommentaryPrompt：组装 System / User Prompt]
    PROMPT --> CHAT[OpenRouter chat/completions：生成串词]
    CHAT -->|核实音乐事实| SEARCH
    SEARCH -.检索结果.-> CHAT
    CHAT -->|清理后的台词；按歌曲对缓存| VM
    VM -->|自动或手动播报：台词、声音设置| TTS[SpeechTTSService]
    TTS -->|OpenRouter audio/speech；失败或无 Key 时使用系统语音| AUDIO[音频播放]
    VM -->|当前歌曲剩余时间与实际/估算语音时长| TIMER[约在结束前 0.7 × 语音时长触发]
    TIMER --> AUDIO
    VM -->|状态、最新实际 Prompt、台词、诊断| UI
```

`MediaLibraryViewModel` 是中心编排层：它维护播放队列、当前歌曲对、异步请求、内存缓存、取消与过期结果检查。默认音乐播放由 MusicKit 的 `ApplicationMusicPlayer` 执行；实验性的 `PrecisionFadeMusicPlayer` 可以通过开关启用。MediaPlayer 的曲库计数主要用于诊断。`KDstTransitionScripts.swift` 是历史样例，未加入 App target，不参与运行时串词。

## 2. 串词 Prompt 如何形成

```mermaid
flowchart LR
    PROFILE[用户在 Prompt 页选择：话量 / 内容 / 态度] --> SILENCE{话量抽样：本次是否播报？}
    SILENCE -->|否| NO[静默：不请求串词]
    SILENCE -->|是| SYS[System 模板：固定规则 + 5 个槽位]
    SONGS[MusicKit：当前歌曲与下一首的 title / artist / composer / genres / album] --> USER[User 基础段：this_song / next_song]
    COLLECTION[合集分析结果：theme、说明或 facts] --> CROLL{合集主题抽样 61.8%}
    CROLL -->|抽中且资料可用| CADD[追加合集点题段]
    ARTIST[音乐人研究结果或转场艺人/作曲家候选] --> AROLL{介绍抽样}
    AROLL -->|抽中且候选可用| AADD[追加音乐人介绍段]
    CADD --> USER
    AADD --> USER
    CADD --> LENGTH[字数目标与范围 × 1.618]
    AADD --> LENGTH
    LENGTH --> SYS
    SYS --> REQ[OpenRouter：system message]
    USER --> REQ2[OpenRouter：user message]
    REQ --> MODEL[Gemini 3.8 Flash；GPT-5 Mini 备用；带网页搜索]
    REQ2 --> MODEL
    MODEL --> SCRIPT[串词文本]
```

若没有追加合集或音乐人段落，话量采用基础字数；两种段落都追加时，`1.618` 倍也只应用一次。随机决定由 App 在发请求前完成，概率规则本身不发给模型。合集分析可能尚未返回，因此某次串词可以只有歌曲信息；后续新请求才有机会使用已获得的主题。

### 2.1 System Prompt 的 5 个填空槽位

源码模板在 [`DJCommentaryPrompt.swift`](RadioDJ/DJCommentaryPrompt.swift) 的 `systemTemplate`；`render(...)` 替换以下槽位。模板里其余关于事实核查、语言、输出格式等规则是固定文本。

| 槽位 | 实际填入内容 | 值从哪里来 | 用户可直接改吗 |
| --- | --- | --- | --- |
| `{taskDescription}` | 单段转场任务；批量模式则是多段相邻转场任务 | `DJCommentaryPrompt.system` / `batchSystem` 的代码常量 | 否 |
| `{responseFormat}` | 单段纯文本输出规则；批量模式则是指定 JSON 键和值的规则 | 同上 | 否 |
| `{talkativeness}` | 目标字数、范围、句数和详略要求 | Prompt 页的“话量”级别 → `DJPersonalityPromptFragments.talkativeness`；批量 System 模板不填此槽位，另在输出规则中设置总字数 | **可选级别**，不能直接编辑文本 |
| `{content}` | 技术流、均衡或哲思流的内容要求 | Prompt 页的“内容”级别 → `DJPersonalityPromptFragments.content` | **可选级别**，不能直接编辑文本 |
| `{attitude}` | 严肃、温情或幽默的表达要求 | Prompt 页的“态度”级别 → `DJPersonalityPromptFragments.attitude` | **可选级别**，不能直接编辑文本 |

话量还控制单段转场是否静默：级别 1 的播报概率是 `75%`，级别 2、3 是 `100%`。基础目标分别是约 `150 / 250 / 350` 字；若追加点题或介绍，则目标和允许范围乘 `1.618` 并四舍五入。性格当前只保存在 ViewModel 内存中，重新启动 App 会回到三个维度均为 2 级。

### 2.2 User Prompt 的运行时变量

单段 User Prompt 由 `DJCommentaryPrompt.pairUserMessage` 创建，包含 `this_song` 与 `next_song`。每首歌实际填入 `(song, artist, composer, genres, album)`；`composer` 或 `genres` 缺失时写“未提供”。这些数据来自 `NativeMusicKitProvider` 读取的 Apple Music 曲库以及播放器同步出的歌曲。歌曲 ID 与时长用于队列、匹配和调度，**不在这段串词歌曲元数据中发送**。

之后 `MediaLibraryViewModel.promptWithCollectionAwareness` 可能在 User Prompt 尾部追加两类段落：

| 可追加内容 | 内容来源 | 加入条件 |
| --- | --- | --- |
| 播放列表/专辑点题 | 合集分析得到的 `theme`；播放列表可带 Apple Music 说明，专辑可带核实过的 `facts` | 已有可采用的分析结果，且本次独立随机抽样命中 `61.8%` |
| 音乐人介绍 | 若合集有主导 Artist/Composer，来自联网研究后缓存的完整 `biography`；否则来自当前→下一首的 Artist/Composer 候选名称 | 研究简介可用且命中 `38.2%`；普通候选命中 `61.8%`。没有候选则不抽样 |

主导音乐人须在至少两首歌的合集中覆盖 `≥75%` 曲目。古典或配乐情形可能优先采用 Composer。研究请求只发姓名与角色，不发整张曲目表。User Prompt 的合集/音乐人附加段在 `DJContextPromptSection` 中生成；这类段落属于**运行时拼接**，不是 `{...}` 槽位。

### 2.3 完整请求与回传

`OpenRouterDJScriptService` 将上述文本作为 `messages = [{role: system}, {role: user}]` 发往 `/api/v1/chat/completions`。串词默认模型为 `google/gemini-3.8-flash`，备用模型为 `openai/gpt-5-mini`，启用 `openrouter:web_search`。返回文本经 URL、引用标记等清理后，按“当前歌曲 ID → 下一首歌曲 ID”（缺 ID 时按规范化歌名和艺人）在本次 App 会话内缓存。Prompt 页显示最近一次**实际请求**的 System、User、随机种子和是否扩展字数；尚无请求时展示当前性格的基础预览。

## 3. 另外两条向模型取资料的 Prompt

| 请求 | System Prompt | User Prompt 中的变量 | 搜索与返回门槛 |
| --- | --- | --- | --- |
| 合集分析 | 固定的“严谨音乐资料分析助手”指令 | 合集名称、类型、全部曲目的歌名/艺人/作曲家/风格/专辑/时长；歌单可加说明、策展人和 Apple 官方标记 | 歌单不调用网页搜索；专辑调用网页搜索。返回 JSON `usable, confidence, theme, facts, sourceURLs`。歌单可信度至少 `0.7`；专辑至少 `0.65` 且需要有效 HTTPS 来源 |
| 主导音乐人研究 | 固定的“严谨音乐资料研究助手”指令 | 主导 Artist 或 Composer 的姓名与角色；要求约 200–400 字简介 | 调用网页搜索。返回 JSON `usable, biography, sourceURLs`；须有有效 HTTPS 来源和非空简介才采用 |

播放列表说明从 MusicKit 的 playlist 元数据取得；有 catalog ID 时还会补查目录版本，优先较完整的 `standardDescription`，否则用 `shortDescription`。专辑资料中的故事与背景由网页搜索结果提供。合集分析结果、音乐人研究结果先进入内存上下文，再按第 2 节的抽样规则进入**后续串词** User Prompt。切换合集会取消旧分析；同一合集的可用音乐人简介在会话内复用。

## 4. 语音请求中的可填写 Prompt

```mermaid
flowchart LR
    SCRIPT[已生成的串词] --> INPUT[OpenRouter TTS input]
    EDIT[用户可编辑：基础声音描述] --> EFFECTIVE[effectiveDeliveryInstructions]
    PROFILE[话量 / 内容 / 态度] -->|追加对应播报提示| EFFECTIVE
    EFFECTIVE -->|仅 Gemini TTS| INST[OpenRouter TTS instructions]
    PICK[用户选择 TTS model / voice] --> REQ[OpenRouter audio/speech]
    INPUT --> REQ
    INST --> REQ
    REQ -->|有效音频与实际时长| PLAY[AVAudioPlayer 播放]
    REQ -->|无 Key 或生成失败| FALLBACK[AVSpeechSynthesizer 系统语音]
```

“基础声音描述”是当前真正可自由填写的 Prompt 文本框，在 Prompt 页和 Metadata 页均可修改；默认文字定义于 `SpeechTTSService.defaultDeliveryInstructions`。发送前，`effectiveDeliveryInstructions` 再拼接性格维度对应的播报要求。它只作为 Gemini TTS 的 `instructions` 参数；Qwen TTS 不发送该参数。TTS 的 `input` 是已经生成的串词，`model` 与 `voice` 是界面选择。模型、声音、基础描述保存在 iPhone `UserDefaults`；默认模型为 Gemini 3.8 Flash TTS，默认声音为 `Gacrux`。OpenRouter TTS 不可用时改用 iOS 系统语音。

## 5. 配置、缓存与当前关闭的分支

| 数据/设置 | 来源与去向 |
| --- | --- |
| OpenRouter API Key | App 的 Metadata 页填写后存入 iPhone Keychain；优先于 Debug 构建时根目录 `.env` 中 `OPENROUTER_API_KEY` 经 Xcode 配置写入 `Info.plist` 的默认值。文档不记录 Key 内容 |
| 曲库、歌单、专辑与歌曲 | iPhone 上 MusicKit 读取；合集、曲目和播放队列由 ViewModel 保存在内存 |
| 串词、合集主题、音乐人简介 | OpenRouter 返回；按转场或合集身份保存在本次运行的内存，不写入持久数据库 |
| 自动播报、实验性精确淡入淡出、随机播放 | 界面开关修改 ViewModel 状态；精确淡入淡出走 `PrecisionFadeMusicPlayer`，默认走 MusicKit 播放路径 |
| 列表批量生成 | `listModeEnabled = false`：界面和运行时路径目前关闭。代码仍保留 `batchSystem` / `batchUserMessage`，以至多 5 首为一组请求 JSON 串词，并进行键、非空与总字数校验 |

## 6. 对应源码

- App 入口与界面：[`RadioDJApp.swift`](RadioDJ/RadioDJApp.swift)、[`ContentView.swift`](RadioDJ/ContentView.swift)、[`DJPromptLabView.swift`](RadioDJ/DJPromptLabView.swift)
- 流程编排与状态：[`MediaLibraryViewModel.swift`](RadioDJ/MediaLibraryViewModel.swift)
- 歌曲数据结构与匹配：[`MusicCore.swift`](RadioDJ/MusicCore.swift)；曲库适配：[`NativeMusicKitProvider.swift`](RadioDJ/NativeMusicKitProvider.swift)
- 串词模板、概率和上下文段落：[`DJCommentaryPrompt.swift`](RadioDJ/DJCommentaryPrompt.swift)、[`DJPersonality.swift`](RadioDJ/DJPersonality.swift)
- OpenRouter 串词、合集分析、音乐人研究：[`OpenRouterDJScriptService.swift`](RadioDJ/OpenRouterDJScriptService.swift)
- TTS、Key 与实验播放：[`SpeechTTSService.swift`](RadioDJ/SpeechTTSService.swift)、[`OpenRouterKeyStore.swift`](RadioDJ/OpenRouterKeyStore.swift)、[`PrecisionFadeMusicPlayer.swift`](RadioDJ/PrecisionFadeMusicPlayer.swift)
