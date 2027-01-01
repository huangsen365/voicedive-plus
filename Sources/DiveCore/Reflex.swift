import Foundation

/// Fixed phrases that run on this Mac without any model. The whole utterance must match.
public enum Reflex {
    public enum Command: Equatable, Sendable {
        case act(Action)
        case stop, endSession, mute, resume, again, confirm, cancel
        case voice(Bool)   // spoken replies on or off
    }

    public static let punctuation = CharacterSet(charactersIn: "，。！？、,.!?;；：:~～…\"“”'‘’").union(.whitespacesAndNewlines)

    public static func normalize(_ s: String) -> String {
        var t = s.lowercased().components(separatedBy: punctuation).joined()
        for p in ["请你", "请", "麻烦你", "麻烦", "帮我", "给我", "please", "canyou", "couldyou", "wouldyou", "please"] where t.hasPrefix(p) && t.count > p.count { t.removeFirst(p.count) }
        for p in ["一下子", "一下", "吧", "呗", "啊", "呀", "哈", "了", "please", "forme"] where t.hasSuffix(p) && t.count > p.count + 1 { t.removeLast(p.count) }
        return t
    }

    static let table: [String: Command] = {
        var d: [String: Command] = [:]
        func add(_ c: Command, _ phrases: String...) { for p in phrases { d[normalize(p)] = c } }
        func key(_ k: String, _ m: String...) -> Command { .act(.key(KeyCombo(k, Set(m)))) }
        add(.act(.scroll(6)), "往下翻", "往下滚", "向下滚动", "往下滑", "下滑", "往下", "向下翻", "继续往下")
        add(.act(.scroll(-6)), "往上翻", "往上滚", "向上滚动", "往上滑", "上滑", "往上", "向上翻", "继续往上")
        add(key("pagedown"), "下一屏", "往下翻一页", "page down")
        add(key("pageup"), "上一屏", "往上翻一页", "page up")
        add(.act(.scroll(-200)), "回到顶部", "翻到最上面", "到顶", "最上面", "滑到顶", "滑到顶部", "滑到最上面", "拉到顶", "滚到顶", "翻到顶", "scroll to top", "scroll to the top", "scroll all the way up", "go to the top", "back to top", "back to the top", "top of the page")
        add(.act(.scroll(200)), "翻到底部", "翻到最下面", "到底", "最下面", "滑到底", "滑到底部", "滑到最下面", "拉到底", "滚到底", "翻到底", "scroll to bottom", "scroll to the bottom", "scroll all the way down", "go to the bottom", "bottom of the page", "scroll to the end")
        add(key("tab", "ctrl"), "下一个标签", "下一个标签页", "next tab", "go to the next tab")
        add(key("tab", "ctrl", "shift"), "上一个标签", "上一个标签页", "previous tab", "go to the previous tab")
        add(key("t", "cmd"), "新建标签", "新建标签页", "新标签页", "打开新标签页", "new tab", "open a new tab", "open new tab")
        add(key("n", "cmd"), "新建窗口", "new window", "open a new window")
        add(key("c", "cmd"), "复制", "拷贝", "copy", "copy that", "copy this", "copy it")
        add(key("v", "cmd"), "粘贴", "paste", "paste it", "paste that", "paste it here")
        add(key("a", "cmd"), "全选", "select all", "select everything")
        add(key("z", "cmd"), "撤销", "撤回上一步", "undo", "undo that", "undo it")
        add(key("z", "cmd", "shift"), "重做", "redo", "redo that")
        add(key("s", "cmd"), "保存", "save", "save it", "save this", "save that")
        add(key("f", "cmd"), "页内查找", "查找", "find", "find on page", "find in page")
        add(key("r", "cmd"), "刷新", "刷新页面", "重新加载", "reload", "refresh", "reload the page", "refresh the page", "refresh this page")
        add(key("[", "cmd"), "后退", "返回上一页", "回到上一页", "上一页网页", "go back", "back", "previous page")
        add(key("]", "cmd"), "前进", "go forward")
        add(key("=", "cmd"), "放大", "zoom in")
        add(key("-", "cmd"), "缩小", "zoom out")
        add(key("m", "cmd"), "最小化", "minimize", "minimize this", "minimize the window", "minimise")
        add(key("f", "cmd", "ctrl"), "全屏", "退出全屏", "full screen", "enter full screen", "exit full screen", "go full screen", "leave full screen")
        add(key("up", "ctrl"), "显示所有窗口", "调度中心", "mission control", "show all windows")
        add(key("space", "cmd"), "聚焦搜索", "spotlight")
        add(key("return"), "回车", "按回车", "press enter", "press return", "hit enter", "hit return")
        add(key("tab"), "下一个输入框", "按tab", "press tab", "next field")
        add(key("escape"), "按esc", "退出弹窗", "escape", "press escape")
        add(.act(.volume(12)), "大声点", "声音大一点", "音量大一点", "调大音量", "volume up", "louder", "turn it up", "turn up the volume", "turn the volume up")
        add(.act(.volume(-12)), "小声点", "声音小一点", "音量小一点", "调小音量", "volume down", "quieter", "turn it down", "turn down the volume", "turn the volume down")
        add(.stop, "停", "停下", "停止", "停一停", "别动", "暂停", "先停", "stop", "pause", "stop it", "stop that", "hold on", "wait", "freeze")
        add(.endSession, "退下", "你退下", "结束会话", "可以退下了", "没事了", "goodbye", "bye", "bye bye", "end session", "end the session", "that's all", "that will be all", "we're done", "dismissed")
        add(.mute, "静音", "别听了", "mute", "stop listening", "mute yourself")
        add(.resume, "继续", "接着做", "继续做", "resume", "continue", "go on", "keep going", "carry on")
        add(.again, "再来一次", "再来", "重复一次", "again", "do it again", "one more time", "once more", "do that again")
        add(.confirm, "确认", "同意", "可以", "确定", "是的", "好的", "发吧", "行", "confirm", "yes", "ok", "okay", "yeah", "yep", "sure", "go ahead", "do it", "yes please")
        add(.cancel, "取消", "不要", "不行", "算了", "不用", "cancel", "no", "nope", "never mind", "forget it", "don't", "no thanks")
        return d
    }()

    /// A hesitation sound carries no request, so it must not replace work in progress.
    public static func isFiller(_ s: String) -> Bool { ["嗯", "嗯嗯", "呃", "额", "啊", "哦", "噢", "哎", "诶", "唉", "那个", "这个", "就是", "然后", "um", "uh", "uhm", "hmm", "mm", "er", "ah", "oh", "well", "so", "and", "like", "youknow"].contains(normalize(s)) }

    /// "天黑了，帮我换成深色模式", "switch to dark mode": a reason may come first, but the request must close the sentence.
    static func appearance(_ t: String) -> Bool? {
        guard t.count <= 40 else { return nil }
        for (dark, names) in [(true, ["深色模式", "暗色模式", "黑暗模式", "夜间模式", "darkmode"]), (false, ["浅色模式", "亮色模式", "明亮模式", "日间模式", "白天模式", "lightmode"])] {
            guard let n = names.first(where: { t.hasSuffix($0) }) else { continue }
            let before = String(t.dropLast(n.count))
            if before.isEmpty { return dark }
            for v in ["换成", "切换到", "切换成", "切到", "切成", "换到", "调成", "改成", "变成", "打开", "开启", "用", "switchto", "changeto", "goto", "turnon", "enable", "use", "backto"] where before.hasSuffix(v) {
                return ["不要", "别", "dont", "donot"].contains(where: before.contains) ? nil : dark
            }
            if ["关掉", "关闭", "退出", "turnoff", "disable"].contains(where: before.hasSuffix) { return ["不要", "别", "dont", "donot"].contains(where: before.contains) ? nil : !dark }
        }
        return nil
    }
    /// "语音回复我", "你怎么不说话", "turn on spoken replies". Only the setting's own name turns the voice off, so that it never goes away by accident.
    static func voice(_ t: String) -> Bool? {
        guard t.count <= 40 else { return nil }
        func fits(_ p: String) -> Bool { t.range(of: "^(?:\(p))$", options: .regularExpression) != nil }
        if fits("(?:你|把|以后|先)*(?:关闭|关掉|关上|不要|不用|别用|取消)(?:语音|声音)(?:回复|回答|回话)(?:我)?|(?:把)?(?:语音|声音)(?:回复|回答|回话)(?:关闭|关掉|关上|关)|(?:以后)?只(?:显示|用)文字(?:回复)?(?:我)?") || fits("(?:turnoff|disable|stop)(?:the)?(?:spokenreplies|voicereplies)") { return false }
        if fits("(?:你|把|以后|都|要|得|应该|可以|记得|必须|也)*(?:打开|开启|恢复|用|使用)?(?:语音|声音|说话)(?:来)?(?:回复|回答|回应|回话)(?:我|打开|开启|要|说话|出来|有声音)*|(?:你)?(?:怎么|为什么|为啥|咋)(?:都|又|还)?(?:不|没|没有)(?:用)?(?:语音|声音|说话|出声|吭声)(?:回复|回答|回应|回话)?(?:我)?|(?:你)?(?:开口|要|得|应该)*(?:说话|出声)") || fits("(?:turnon|enable)(?:the)?(?:spokenreplies|voicereplies)|(?:speak|talk|reply|answer)(?:tome)?(?:outloud|aloud)|(?:speak|talk)tome|whyareyou(?:so)?(?:silent|quiet)|whydontyou(?:speak|talk)(?:tome)?") { return true }
        return nil
    }
    /// Whether the sentence only wants an answer. A request stays one when it is put politely ("能不能帮我打开微信") or has a question word in it ("把那几张图发给他").
    public static func isQuestion(_ s: String) -> Bool {
        func has(_ p: String) -> Bool { s.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        if !s.isEastAsian { return has(#"^(?:so|and|but|well|hey)?[\s,]*(?:what|how|why|who|whose|where|which|when|is|are|am|do|does|did|was|were|has|have|should|will)\b"#) }   // "can you open it?" is a request
        let lead = "^(?:请问|请|你|麻烦你?|再|先|然后|那|就|现在|，|,|\\s)*", verb = "(?:给.{1,8}?(?:发|打|写|说|留言|回)|跟.{1,8}?说|帮我?|给我|替我|把|打开|关闭|关掉|关上|播放|搜索?|切换?到?|换成|新建|发给?|写|读一下|念一下|翻译|总结|整理|记住?|告诉|回复|约|订|放大|缩小|点一下|点击|往下|往上)(?!了|过|什么|谁|哪|几|多少)"
        if has("(?:了|过)(?:吗|没有|没)[？?。\\s]*$") { return true }   // "帮我发了吗"
        if has(lead + "(?:能不能|可不可以|可以|能|可否|能否)(?:请|麻烦|再|先|也|你)*" + verb) || has(lead + "(?:帮我|给我|替我|麻烦)(?!什么|谁|哪|几|多少)") { return false }
        if has("(?:吗|呢|没有|没)[？?。\\s]*$") && !has("(?:好|行|可以)吗[？?。\\s]*$") { return true }
        if has(lead + verb) { return false }
        return ["吗", "呢", "什么", "怎么", "为什么", "谁", "哪", "多少", "几", "是不是", "能不能", "有没有", "?", "？"].contains { s.contains($0) }
    }

    /// The many ways of asking for a scroll: "网页再往下滑一点", "向下划", "鼠标往上滚". Six steps are about three quarters of a page.
    static func scroll(_ t: String) -> Int? {
        let pattern = #"^(?:再|继续|接着|然后|把|让|网页|页面|屏幕|浏览器|鼠标|滚轮|窗口|内容|给我|帮我|你)*(?:往|向|朝)?(下|上)(?:面|边)?(?:滑动|滚动|滑|翻|滚|拉|划|刷|挪)(?:下去|上去|下来|上来|一下)?(?:网页|页面|屏幕|鼠标|滚轮)?(一点点|一点儿|一点|一些|点|半屏|半页|一页|一屏|两页|两屏|三页|三屏)?$"#
        guard let m = try? NSRegularExpression(pattern: pattern).firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let d = Range(m.range(at: 1), in: t) else { return scrollEnglish(t) }
        let much = Range(m.range(at: 2), in: t).map { String(t[$0]) } ?? ""
        let n = much.hasPrefix("两") ? 14 : much.hasPrefix("三") ? 21 : much.hasPrefix("一页") || much.hasPrefix("一屏") ? 7 : much.hasPrefix("半") ? 4 : much.isEmpty ? 6 : 2
        return t[d] == "下" ? n : -n
    }

    /// "Scroll down a bit", "scroll the page up", "keep scrolling down", without the spaces.
    private static func scrollEnglish(_ t: String) -> Int? {
        let pattern = #"^(?:now|then|and|just|keep|continue)*(?:scroll|scrolling|swipe|go|move)(?:the|this)?(?:page|window|screen)?(down|up)(?:the|this)?(?:page|window|screen)?(alittlebit|alittle|abit|slightly|halfapage|apage|onepage|ascreen|twopages|threepages)?(?:more|further|again)?$"#
        guard let m = try? NSRegularExpression(pattern: pattern).firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let d = Range(m.range(at: 1), in: t) else { return nil }
        let much = Range(m.range(at: 2), in: t).map { String(t[$0]) } ?? ""
        let n = ["": 6, "halfapage": 4, "apage": 7, "onepage": 7, "ascreen": 7, "twopages": 14, "threepages": 21][much] ?? 2
        return t[d] == "down" ? n : -n
    }

    static let openPrefixes = ["打开", "切换到", "切到", "启动", "回到", "去", "open", "switchbackto", "switchto", "launch", "start", "gobackto", "goto", "bringup"]
    /// The name without "the" or "app" around it.
    private static func bare(_ n: String) -> String {
        var t = n
        for p in ["the", "my"] where t.hasPrefix(p) && t.count > p.count { t.removeFirst(p.count); break }
        for p in ["application", "app", "window"] where t.hasSuffix(p) && t.count > p.count { t.removeLast(p.count); break }
        return t
    }

    /// Returns the command and how long the text must stay unchanged before it may fire.
    public static func match(_ heard: String, windows: [WindowInfo] = [], resolveApp: (String) -> String? = { _ in nil }) -> (command: Command, settle: Double)? {
        let t = normalize(heard)
        guard !t.isEmpty else { return nil }
        if let c = table[t] { return (c, 0.12) }
        if let n = scroll(t) { return (.act(.scroll(n)), 0.12) }
        if let on = voice(t) { return (.voice(on), 0.2) }
        if let dark = appearance(t) { return (.act(.appearance(dark: dark)), 0.2) }
        for p in openPrefixes where t.hasPrefix(p) && t.count > p.count {
            let full = String(t.dropFirst(p.count)), short = p.first!.isASCII ? bare(full) : full
            for name in short == full ? [full] : [full, short] {
                if !["打开", "open", "启动", "launch", "start"].contains(p),
                   let w = windows.first(where: { normalize($0.app) == name || (!$0.title.isEmpty && normalize($0.title) == name) }) {
                    return (.act(.focusWindow(w)), 0.3)
                }
                // "打开设置" may still grow into "打开设置里的蓝牙", so wait a little longer.
                if let app = resolveApp(name) { return (.act(.openApp(app)), 0.3) }
            }
        }
        return nil
    }
}

/// Tells the app's own voice, picked up by the microphone, from the user's.
public enum Echo {
    public static func matches(_ heard: String, said: String) -> Bool {
        let h = Reflex.normalize(heard), r = Reflex.normalize(said)
        guard !r.isEmpty else { return false }
        if h.isEmpty { return true }
        if heard.isEastAsian || said.isEastAsian {
            if r.contains(h) { return true }
            let a = Candidates.bigrams(h), b = Candidates.bigrams(r)
            return Double(a.intersection(b).count) / Double(max(1, a.count)) > 0.5
        }
        // English words share too many letter pairs for that, so whole words are compared. A short answer such as "yes" is never taken for an echo.
        func words(_ s: String) -> [String] { s.lowercased().components(separatedBy: Reflex.punctuation).filter { !$0.isEmpty } }
        let a = words(heard), b = Set(words(said))
        if a.count < 3, Reflex.match(heard) != nil { return false }
        return Double(a.filter(b.contains).count) / Double(a.count) >= 0.75
    }
    /// The same by sound, for words the recogniser wrote with other characters: 好的老本 for 好的老板.
    public static func sounds(_ heard: String, like said: String) -> Bool {
        let a = syllables(heard), b = syllables(said)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a.count == 1 { return b.contains(a[0]) }
        func pairs(_ x: [String]) -> Set<String> { Set(zip(x, x.dropFirst()).map { $0 + " " + $1 }) }
        let p = pairs(a); return Double(p.intersection(pairs(b)).count) / Double(p.count) >= 0.5
    }
    /// Pinyin without tones, and without the differences that are lost first when it is faint.
    static func syllables(_ s: String) -> [String] {
        (s.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? s).lowercased().split { !$0.isLetter && !$0.isNumber }.map {
            var w = String($0)
            for (x, y) in [("zh", "z"), ("ch", "c"), ("sh", "s")] where w.hasPrefix(x) { w = y + w.dropFirst(2) }
            return w.count > 2 && w.hasSuffix("ng") ? String(w.dropLast()) : w
        }
    }
}
