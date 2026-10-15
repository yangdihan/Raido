import Foundation

enum KDstTransitionScripts {
    private struct TransitionKey: Hashable {
        let currentTitle: String
        let currentArtist: String
        let nextTitle: String
        let nextArtist: String

        init(currentTitle: String, currentArtist: String, nextTitle: String, nextArtist: String) {
            self.currentTitle = SongMetadataNormalizer.normalize(currentTitle)
            self.currentArtist = SongMetadataNormalizer.normalize(currentArtist)
            self.nextTitle = SongMetadataNormalizer.normalize(nextTitle)
            self.nextArtist = SongMetadataNormalizer.normalize(nextArtist)
        }
    }

    static func script(from currentSong: SongSummary, to nextSong: SongSummary) -> String? {
        scripts[TransitionKey(
            currentTitle: currentSong.title,
            currentArtist: currentSong.artist,
            nextTitle: nextSong.title,
            nextArtist: nextSong.artist
        )]
    }

    private static let scripts: [TransitionKey: String] = [
        key("Slow Ride", "Foghat", "Green River", "Creedence Clearwater Revival"): "Foghat 的 Slow Ride，光听名字就知道不着急。这首歌最有意思的地方，是它明明叫 Slow Ride，却能让人忍不住跟着节奏踩油门。当然，最好别真的踩。接下来换个地方，跟着 Creedence Clearwater Revival 去 Green River 走一趟。John Fogerty 的声音一出来，仿佛空气里都有了美国南方的湿气。有趣的是，这支乐队其实来自加州。看来音乐里的南方，有时候比地图上的还要真实。",
        key("Green River", "Creedence Clearwater Revival", "Barracuda", "Heart"): "从 Green River 的河水里出来，咱们这回遇上的可不是什么温顺的小鱼。Heart 的 Barracuda，名字就是梭鱼，一种牙齿锋利、游得飞快的掠食者。这首歌背后的火气也是真的：Ann Wilson 对音乐行业里关于她和妹妹 Nancy 的恶意传闻忍无可忍，于是有了这首充满攻击性的摇滚经典。听听那个吉他 riff，简直像有人把愤怒直接接进了放大器。",
        key("Barracuda", "Heart", "Strutter", "Kiss"): "刚才 Heart 用 Barracuda 证明了一件事：愤怒如果配上好吉他，有时候还挺好听。接下来这几位就完全不打算掩饰自己的态度了。Kiss 的 Strutter，来自他们 1974 年的首张专辑。那个时候，Kiss 已经开始把摇滚乐变成一场视觉奇观。不过这首歌最迷人的，倒不是化妆或者舞台效果，而是那股大摇大摆的自信。你甚至能听出一双高跟靴走过来的声音。",
        key("Strutter", "Kiss", "Young Turks", "Rod Stewart"): "Kiss 的 Strutter 像是在街上走路都要自带聚光灯。接下来 Rod Stewart 的 Young Turks，也讲年轻人，不过这回他们可不是出来摆造型的，而是准备离家出走，追求自己的生活。1981 年的 Rod Stewart 已经开始拥抱合成器和新浪潮的声音，跟他早年的粗粝摇滚很不一样。但那副沙哑嗓子还是老样子。仿佛一个在酒吧唱了二十年歌的人，突然发现自己也可以跳迪斯科。",
        key("Young Turks", "Rod Stewart", "Runnin' Down a Dream", "Tom Petty"): "Young Turks 里那对年轻人，带着爱情和一点点不切实际的勇气上路了。既然已经出发，不如继续开下去。Tom Petty 的 Runnin' Down a Dream，就是那种特别适合公路的歌。它还提到了 Del Shannon 的 Runaway，算是给早期摇滚前辈打了个招呼。Tom Petty 最厉害的地方，就是能把几个简单的和弦变成一种自由的感觉。听着听着，你可能就想把导航关掉了。",
        key("Runnin' Down a Dream", "Tom Petty", "Woman to Woman", "Joe Cocker"): "Tom Petty 刚带我们在公路上追逐梦想，接下来稍微换个节奏。Joe Cocker 的 Woman to Woman，是一首特别有意思的歌：你可能不熟悉它的名字，但它的钢琴旋律很可能早就钻进过你的耳朵。因为 1996 年，2Pac 的 California Love 就采样了这首歌。没错，英国蓝眼灵魂乐歌手 Joe Cocker，居然成了西海岸嘻哈经典的一部分。音乐史有时候就像一场跨越几十年的接力赛。",
        key("Woman to Woman", "Joe Cocker", "Get Down to It", "Humble Pie"): "Joe Cocker 那种唱歌方式，简直像每一句歌词都得从灵魂深处硬拽出来。接下来的 Humble Pie 也不是省油的灯。这支英国乐队曾经有过 Peter Frampton 和 Steve Marriott 这样的狠角色。Get Down to It 里那股粗糙、热腾腾的节奏，正是七十年代蓝调摇滚最让人上瘾的地方。不需要多精致的制作，几个乐手凑在一起，只要 groove 对了，剩下的事情交给音箱就行。",
        key("Get Down to It", "Humble Pie", "Some Kind of Wonderful", "Grand Funk Railroad"): "刚才 Humble Pie 让我们见识了一下什么叫做不拐弯抹角的摇滚。Grand Funk Railroad 的 Some Kind of Wonderful 也很直接，甚至连复杂的歌词都懒得写。这首歌原本是 Soul Brothers Six 在六十年代录制的，到了 Grand Funk 手里，就变成了一场热闹的摇滚合唱。最精彩的是中间那段一问一答，简直像主唱把整个房间都拉进了乐队。一个人唱歌叫表演，一群人一起吼，那就叫派对。",
        key("Some Kind of Wonderful", "Grand Funk Railroad", "Free Bird", "Lynyrd Skynyrd"): "Some Kind of Wonderful 还在热热闹闹地庆祝爱情，下一首却要谈谈自由的代价。Lynyrd Skynyrd 的 Free Bird，前半段是一首忧伤的抒情歌，后半段突然变成吉他手的马拉松比赛。现场演出时，观众常常会大喊 Free Bird，要求乐队演奏它。这大概是摇滚史上最著名的点歌梗之一。要是你身边有吉他手，接下来几分钟最好别打扰他，他可能正忙着在空气里弹 solo。",
        key("Free Bird", "Lynyrd Skynyrd", "A Horse with No Name", "America"): "Free Bird 的吉他终于飞完了，咱们也该找个地方降落。接下来，America 的 A Horse with No Name，直接把我们带进沙漠。很奇妙，这首歌的编曲其实非常简单，几个和弦反复循环，却能让人听出一望无际的荒凉。还有个有趣的误会：不少人第一次听这首歌，都以为是 Neil Young 唱的。连 Neil Young 自己都知道这事。看来有时候，想在沙漠里迷路，连声音都可能认错。",
        key("A Horse with No Name", "America", "Eminence Front", "The Who"): "America 刚带我们骑着一匹没名字的马穿过沙漠，接下来 The Who 要带我们进入另一个世界：一个人人都在装模作样的世界。Eminence Front 这个词，大概可以理解成用光鲜的外表掩盖真实的自己。Pete Townshend 用一段冷冰冰、却又特别抓耳的合成器节奏，把这种虚伪感做成了舞曲。The Who 年轻时砸吉他，到了八十年代，开始用键盘拆穿人性。破坏力倒是一点没减。",
        key("Eminence Front", "The Who", "Smokin'", "Boston"): "The Who 的 Eminence Front 刚刚提醒我们，外表光鲜的人未必真有那么风光。接下来 Boston 就不打算思考这些复杂的人生问题了。Smokin'，顾名思义，就是要痛痛快快地来一场摇滚狂欢。Boston 的首张专辑在 1976 年横空出世，Tom Scholz 这个麻省理工毕业的工程师，用自己设计的设备打造出了极其精密的吉他音色。你听到的是狂野摇滚，背后却可能是一个工程师在认真调电路。摇滚也可以很理工男。",
        key("Smokin'", "Boston", "Two Tickets to Paradise", "Eddie Money"): "Boston 的 Smokin' 刚把气氛炒热，接下来 Eddie Money 已经准备好两张去天堂的票了。Two Tickets to Paradise，可能是摇滚史上最有说服力的临时旅行邀请之一。不需要解释目的地，不需要规划行程，甚至连返程票都没提。Eddie Money 原本还曾接受过警察训练，最后却选择当摇滚歌手。看来有些人天生就不适合按规定路线走。好了，票已经买好了，出发吧。",
        key("Two Tickets to Paradise", "Eddie Money", "Somebody Up There Likes Me", "David Bowie"): "Eddie Money 刚给我们开出了两张去天堂的票，David Bowie 这边倒好，直接开始琢磨天上是不是有人特别关照自己。Somebody Up There Likes Me 收录在 1975 年的 Young Americans 里，那是 Bowie 深深迷上美国灵魂乐的时期。不过别被这首歌轻快的节奏骗了，它谈的可不只是好运气，还有名人崇拜和大众心理。Bowie 就有这种本事：让你一边跟着节奏摇摆，一边怀疑自己是不是被什么人洗脑了。"
    ]

    private static func key(_ currentTitle: String, _ currentArtist: String, _ nextTitle: String, _ nextArtist: String) -> TransitionKey {
        TransitionKey(
            currentTitle: currentTitle,
            currentArtist: currentArtist,
            nextTitle: nextTitle,
            nextArtist: nextArtist
        )
    }
}
