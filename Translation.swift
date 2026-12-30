import Foundation

enum TranslationDisposition: String, Codable {
    case rewritten
    case clarification
    case unchanged
}

struct Translation: Codable {
    let title: String
    let body: String
    let referenceIDs: [String]
    let referenceApplications: [String: String]?
    let disposition: TranslationDisposition
    let fromAgent: Bool

    init(title: String, body: String, referenceIDs: [String], referenceApplications: [String: String]? = nil,
         disposition: TranslationDisposition = .rewritten, fromAgent: Bool = false) {
        self.title = title
        self.body = body
        self.referenceIDs = referenceIDs
        self.referenceApplications = referenceApplications
        self.disposition = disposition
        self.fromAgent = fromAgent
    }

    private(set) var pending: String?
    func addingPending(_ items: [String], label: String = "待确认") -> Translation {
        guard !items.isEmpty else { return self }
        let note = "\n\n" + label + "：" + items.joined(separator: "；")
        var result = Translation(title: title, body: body + note, referenceIDs: referenceIDs,
                                 referenceApplications: referenceApplications)
        result.pending = note
        return result
    }

    var prompt: String { body }
    static let unavailable = Translation(title: "", body: "", referenceIDs: [])

    static func unchanged(_ source: String) -> Translation {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unavailable }
        return Translation(title: "保留原句", body: source, referenceIDs: [], disposition: .unchanged)
    }

    func isValid(for source: String) -> Bool {
        if disposition == .unchanged {
            return !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && body == source && referenceIDs.isEmpty && referenceApplications?.isEmpty != false
        }
        // The local anti-echo heuristic also rejects useful instructions with literal constraints.
        if fromAgent {
            return !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && body != source
        }
        if disposition == .clarification {
            guard referenceIDs.isEmpty, body.last == "？" || body.last == "?",
                  RewritePolicy.clauses(body, sentencesOnly: true).count == 1 else { return false }
        }
        if let pending, body.hasSuffix(pending) {
            return RewritePolicy.accepts(source: source, output: String(body.dropLast(pending.count)))
        }
        return RewritePolicy.accepts(source: source, output: body)
    }
}

/// Shared by the offline composer, the model response decoder and the presentation boundary.
enum RewritePolicy {
    // Separators inside a quotation, a code span or a grouped number belong to the payload.
    static func clauses(_ text: String, sentencesOnly: Bool = false) -> [String] {
        let pairs: [Character: Character] = ["“":"”", "「":"」", "『":"』", "‘":"’", "\"":"\"", "\u{60}":"\u{60}", "（":"）", "(":")", "《":"》"]
        var ends: [Character] = []
        var result: [String] = []
        var buffer = ""
        func finish() {
            let part = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty { result.append(part) }
            buffer = ""
        }
        for i in text.indices {
            let ch = text[i]
            if ch == ends.last { ends.removeLast() }
            else if let end = pairs[ch] { ends.append(end) }
            if ends.isEmpty {
                if "。！？!?；;\n\r".contains(ch) { finish(); continue }
                if !sentencesOnly && "，,".contains(ch) {
                    let next = text.index(after: i)
                    if !(buffer.last?.isNumber == true && next < text.endIndex && text[next].isNumber) {
                        finish()
                        continue
                    }
                }
            }
            buffer.append(ch)
        }
        finish()
        return result
    }

    static func stripSpeech(_ text: String) -> String {
        text.replacingOccurrences(of: #"^(?:(?:嗯+|呃+|额+|那个|然后|就是|麻烦你|麻烦|能不能帮我|请你|请(?!假|求)|帮我|帮忙|给我|我想要|我想|我希望|希望你|能否帮我)[，、,\s]*)+"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?:呗|吧|啊|呀|呢|嘛)+$"#, with: "", options: .regularExpression)
    }

    private static func key(_ text: String) -> String {
        let content = text.replacingOccurrences(of: #"^(?:原句|原话|原始输入|原始需求|用户需求|用户输入|目标|任务|需求|指令|提示词|改写结果)\s*[:：]\s*"#,
                                                with: "", options: .regularExpression)
        let compact = content.lowercased().filter { $0.isLetter || $0.isNumber }
        return stripSpeech(compact).replacingOccurrences(of: "一下", with: "")
    }

    static func isGreeting(_ input: String) -> Bool {
        let text = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return ["早上好", "上午好", "中午好", "下午好", "晚上好", "早安", "晚安", "你好", "您好",
                "嗨", "哈喽", "hello", "hi", "谢谢", "谢谢你", "多谢", "多谢啦", "辛苦了", "再见", "明天见",
                "收到", "好", "好的", "ok", "okay"].contains(text)
    }

    static func shouldReturnOriginal(_ input: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if text.range(of: #"^(?:请)?(?:不(?:要|用)改写|原样返回|照原样发回)(?:原句|这句话)?(?:[。！!，,：:]|$)"#,
                      options: .regularExpression) != nil { return true }
        let content = key(text)
        let greetings = ["早上好", "上午好", "中午好", "下午好", "晚上好", "早安", "晚安", "你好", "您好",
                         "嗨", "哈喽", "hello", "hi", "谢谢", "谢谢你", "辛苦了", "再见", "明天见", "收到", "好", "好的", "ok", "okay"]
        return content.isEmpty || greetings.contains(content)
    }

    static func accepts(source: String, output: String) -> Bool {
        let original = key(source)
        let rewritten = key(output)
        guard !original.isEmpty, !rewritten.isEmpty, original != rewritten else { return false }
        // Catch a pasted request even when surrounded by a heading and a useful method.
        if original.count >= 6 && rewritten.contains(original) { return false }
        let sentences = clauses(output, sentencesOnly: true).map(key)
        var seen = Set<String>()
        for sentence in sentences where !sentence.isEmpty {
            if sentence == original || !seen.insert(sentence).inserted { return false }
        }
        let parts = Set(clauses(output).map(key))
        if parts.contains(original) { return false }
        // Keep literal restrictions and data, but disallow individual task clauses copied
        // along with them. A filename or a short noun inside a new sentence is fine.
        for part in clauses(source) {
            let token = key(part)
            guard token.count >= 4, parts.contains(token) || (token.count >= 8 && rewritten.contains(token)) else { continue }
            if token.range(of: #"^(?:也?不|别|只|仅|须|需|必须|保留|保持|确保|禁止|限制|最多|至少|原样|排除|不得|前提|字数|总预算)"#,
                           options: .regularExpression) == nil { return false }
        }
        return true
    }
}

enum MatchingPolicy {
    static let languagePrefix = #"^用\s*(中文|英文|英语|普通话|粤语|德语|法语|日语|韩语|西班牙语|葡萄牙语|俄语|[A-Za-z]{2,24})\s*"#
    static let mediaAsset = "视频|短片|成片|音频|录音|播客|口播片段|镜头|片段|素材|画面|旁白"

    enum Intent: Hashable {
        case reply, briefing, writing, fault, performance, mediaTrimming, mediaPacing, interface, evidence, planning
    }

    struct Assessment {
        let intents: Set<Intent>
        let literal: Bool
        let direct: Bool
        let advisory: Bool
        let noChanges: Bool
        let measurementOnly: Bool
        let simplify: Bool
    }

    private struct Signals {
        let task: String
        let first: String
        let context: String

        init(tasks: [String], limits: [String]) {
            let payload = #"“[^”]*”|「[^」]*」|『[^』]*』|‘[^’]*’|\"[^\"]*\"|`[^`]*`"#
            let phrases = tasks.map {
                RewritePolicy.stripSpeech($0).replacingOccurrences(of: payload, with: "〈素材〉", options: .regularExpression)
            }
            task = phrases.joined(separator: "，")
            first = (phrases.first ?? "").replacingOccurrences(
                of: #"^(?:可以帮我|能帮我|我(?:们)?(?:需要|准备|打算|计划|要|得))"#,
                with: "", options: .regularExpression)
                .replacingOccurrences(of: MatchingPolicy.languagePrefix, with: "", options: .regularExpression)
            context = (phrases + limits).joined(separator: "，")
        }

        func has(_ pattern: String) -> Bool { matches(pattern, in: task) }
        func starts(_ pattern: String) -> Bool { matches("^(?:" + pattern + ")", in: first) }
        func scope(_ pattern: String) -> Bool { matches(pattern, in: context) }

        private func matches(_ pattern: String, in text: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }

        var evidenceAction: Bool {
            starts("从.{1,20}出发|(?:请|先|只|仅)?(?:分析|调研|研究|调查|对比|比较|整理资料|找资料|总结|复盘|核实|核对|解释|审查|评估)")
        }

        var concreteEdit: Bool {
            starts(#"(?:把|将).{1,35}(?:的颜色|颜色)?(?:改为|改成|换成|设为|设置为|调成)(?:.{1,6}色|#[A-Fa-f0-9]{3,8})|(?:把|将).{0,35}(?:标题|名称|文件名|文案|文稿|文字|提示语|标签|字段名)(?:改为|改成|换成|设为|设置为).+|(?:把|将).{1,35}(?:改名为|重命名为|移到|移至|挪到)"#)
        }

        var drafting: Bool {
            let action = #"(?:写|拟|起草|撰写|润色|改写|拟定|重写|制作|准备(?!降低|缩短|加快|优化|改善|修复|解决|排查|检查|测量|测试)|生成|设计|做)"#
            return starts("(?:请|先|直接|根据.{1,26}?)?" + action)
                && !starts(action + #".{1,24}(?:的时候|过程中|后|时)(?:就|总|会|容易|出现|很|变|有点|太)*?(?:慢|卡|崩溃|闪退|报错)"#)
        }

        var incident: Bool {
            has(#"闪退|崩溃|崩了|报错|卡死|死机|黑屏|白屏|(?:突然|意外|异常)退出|打不开|无响应|没反应|bug\b|crash|exception|报了错|程序出错|修复.{0,12}(?:问题|错误|故障)|故障|错误码"#)
        }

        var technical: Bool {
            has(#"程序|代码|运行|脚本|接口|延迟|性能|加载|算法|编译|数据库|渲染|函数|执行时间|软件|系统|应用|app\b|sql|python|服务|页面|网站|网页|启动|响应|查询|导出|批处理|faster|speed up"#)
        }

        var speed: Bool {
            has(#"加快|加速|提速|速度|变快|快(?:一?点|一?些)|更快|能快多少|最快能|快.{0,6}倍|慢|耗时|性能|延迟|卡顿|(?:运行|执行|加载|启动|响应)时间|faster|speed up|(?:降到|缩短到)\s*[0-9]+\s*(ms|毫秒|秒)"#)
                || (technical && has(#"有点卡|很卡|太卡|卡得|卡了|卡\s*$"#))
        }

        var mediaPacing: Bool {
            speed && has("动画|视频|播放|语速|音频|镜头|节奏|配音|旁白|转场")
                && !has("导出|导入|渲染|编码|播放.{0,6}(?:卡|掉帧|延迟)|延迟|渲染耗时|加载|卡顿|程序|编译|脚本|运行")
        }

        var mediaTrimming: Bool {
            if has("剪短|剪得.{0,3}短|剪紧凑|剪(?:辑)?(?:到|至|成)|压短|裁短|剪掉|剪去|裁掉|截掉|精剪"),
               has(MatchingPolicy.mediaAsset + "|口播|采访|开头|结尾|片头|片尾|秒|分钟") { return true }
            guard has(MatchingPolicy.mediaAsset), !has("(?:视频|口播|录音|旁白).{0,3}(?:文案|脚本|字幕稿)") else { return false }
            return has("缩短|压缩.{0,5}时长|精简|删减|太长了?|有点长|(?:时长|片长).{0,6}(?:控制|缩到|压到|压缩|缩短)")
                && !has("(?:导出|导入|转码|渲染|编码|加载).{0,4}(?:时间|耗时|时长|速度)|文件(?:大小|体积)")
        }
    }

    private struct Rule {
        let intent: Intent
        let detects: (Signals) -> Bool
        let guide: String
    }

    // The same catalog provides the local candidates and the model's routing guidance.
    private static let rules: [Rule] = [
        Rule(intent: .reply, detects: {
            $0.starts(#"(?:给|向).{1,28}(?:回|回复|回覆|答复)|(?:先|直接|(?:我)?(?:该|要)?(?:怎么|如何))?(?:回复|回覆|答复|回应|回|回信)(?:.{0,26}(?:邮件|来信|信件|私信|消息|留言|评论|短信|微信|客户|对方|收件人|同事|领导|用户|甲方|乙方|他|她))|(?:这封|这条|这个|对方的).{1,24}(?:怎么|如何|该不该|要不要|该怎么)(?:回|答复)"#)
                || ($0.has("来信|邮件|私信|消息|留言|评论|短信|微信") && $0.has("(?:怎么|如何|该怎么)(?:回|答复)"))
        }, guide: "需要回复邮件、消息、评论或其他现成沟通材料，而回复目的隐含时，用 restate，让执行者先用自己的话复述希望对方知道什么、做什么。缺原文时先索取，确认后起草。目的明确或明确要求直接起草时按原要求写。"),
        Rule(intent: .briefing, detects: {
            ($0.drafting || $0.starts("(?:给|为|面向).{1,24}(?:写|做|准备|制作|拟|列|汇报|展示|设计)|(?:列|出|策划|筹备)"))
                && $0.has(#"PPT(?![A-Za-z0-9_])|幻灯片|演示文稿|汇报|复盘汇报|提案|路演|演讲|分享会|宣讲"#)
        }, guide: "制作汇报、演示、路演或提案。已经知道交付物，但受众、主题或期望决定不明时，用 interview，让执行者一次只问一个仍缺的问题，再按回答列提纲。已知字段直接沿用。"),
        Rule(intent: .writing, detects: {
            !$0.evidenceAction && !$0.mediaPacing && !$0.mediaTrimming && $0.has(#"文案|推文|文章|小红书|邮件|发言稿|演讲稿|口播|朋友圈|广告语|润色|改写|写.{0,18}(?:信|诗|故事|通知|介绍|总结|标题|简介|报告|教程)"#)
        }, guide: "撰稿或改稿。需要删减才用 subtract。明确是成稿且依赖给定事实才用 raw。语气、篇幅和逐字保留的素材属于硬限制；交付已经明确时尽量简短。"),
        Rule(intent: .fault, detects: {
            $0.incident && !$0.drafting && !$0.concreteEdit
        }, guide: "排查软件异常。明确只诊断时用 repro 或 sharpen，遵守日志、复现、代码改动等范围。开放的反复异常退出可用 wishPrevent 加 rootCause，把目标推进到消除同一根因及验证防复发。"),
        Rule(intent: .mediaTrimming, detects: { $0.mediaTrimming && !$0.drafting && !$0.concreteEdit },
             guide: "缩短视频或音频的成片时长、剪掉特定片段或精简素材。给了目标时长、缩短多少或删除范围就保留；目标开放时，可用 subtract，优先去掉空白和重复，保留关键信息，按需确认目标时长。保持原有播放速度，除非用户要求变速。"),
        Rule(intent: .mediaPacing, detects: { $0.mediaPacing && !$0.mediaTrimming && !$0.drafting },
             guide: "内容的播放速度、动画节奏或语速属于创作调整。需要时用 prove 实际试播；出现卡顿、导出慢、加载慢等实际性能症状时按软件性能判断。"),
        Rule(intent: .performance, detects: {
            $0.speed && !$0.mediaPacing && !$0.mediaTrimming && !$0.drafting && !$0.concreteEdit
                && ($0.technical || $0.starts("(?:请)?(?:把?(?:这个|它)?再?)?(?:加快|加速|提速|变快|快(?:一点|些|一下))")
                    || $0.has("提速|卡顿|能快多少|加快到|加快.{0,7}倍|加速.{0,7}倍"))
                && !$0.scope(#"(?:不要|别|不用|无需|不是要|不需要)(?:再|进行)?(?:加速|提速|加快|优化性能)(?:[，,。 ]|$)"#)
        }, guide: "软件操作慢或需要提速。benchmark 要求测量用户感知的完整步骤。开放且目标模糊时，可用 ambition 给出 100 倍挑战；指定指标、小改或仅测量时照做，实测决定结果。"),
        Rule(intent: .interface, detects: {
            !$0.evidenceAction && $0.has(#"界面|页面|页(?=做得|做的|做成|改得|改成|优化|看起来)|这页|该页|排版|版式|视觉|布局|按钮|字体|配色|高级感|高级一点|更高级|好看一点|太丑|动效|ui\b|网页|交互"#)
        }, guide: "设计与体验。主观感受可用 reframe 写成视觉层级、留白、对比度或反馈等可检查的改变；减少干扰时用 subtract。明确指定的颜色、位置或文案直接改写。"),
        Rule(intent: .evidence, detects: {
            $0.evidenceAction || (!$0.technical && $0.has("数据|报告|证据|对比|比较|分析|总结|复盘") && !$0.drafting)
        }, guide: "调研、比较、核对或复盘。用 raw 把判断落到原始材料，用 sharpen 区分已知事实和待验证的判断。保留时间、口径、指标、排除项和禁止推断的要求。"),
        Rule(intent: .planning, detects: {
            $0.starts(#"(?:先|直接|帮我)?(?:规划|策划|安排|制定|制订|设计|做|给|为|写|起草|准备|弄|列|想|组织|筹备).{0,32}(?:方案|计划|行程|路线|课程|培训|活动|工作坊|旅行|学习|项目|会议|发布会|研讨会|聚会)"#)
                || $0.starts("规划|策划|筹备")
                || ($0.has("计划|培训|活动|工作坊|旅行|学习|项目|会议|发布会|研讨会|聚会") && $0.has("(?:^|[，,])(?:帮我|先)?(?:规划|策划|安排|筹备)"))
        }, guide: "未定方向的计划、培训、活动与方案。交付物明确但受众、目的或关键限制未给时可用 interview 逐项补齐；预算、时长、对象和目标已给时沿用，避免重复询问。")
    ]

    static func assess(tasks: [String], limits: [String], source: String? = nil) -> Assessment {
        let signals = Signals(tasks: tasks, limits: limits)
        let translationAction = signals.starts("逐字翻译|翻译(?!器|规则|功能|模式|引擎|流程|质量|结果|版本)")
            || signals.has(#"(?:翻译成|译成|翻成|翻译为)\s*(?:中文|英文|简体中文|繁体中文|普通话|粤语|English|French|German|Spanish|Japanese|Korean|[\p{Han}]{1,14}[语文](?=[，,。；;]|$))"#)
        let literal = translationAction || signals.starts("只做转写|只整理口述|原样输出|一字不改|只改错别字")
            || signals.scope("不要扩写|别扩写|不要补充|不要加任何")
        let direct = signals.concreteEdit
            || signals.scope(#"直接(?:写|回复|答复|出稿|输出|给|列|做|制作|起草)|先(?:给|列|输出|返回)(?:正文|草稿|成稿|回信|回复|大纲|PPT)|(?:别|不要|不用|不必|无需|不)(?:再)?(?:提问|追问|问我|问问题|确认|采访)|(?:只|仅)(?:要|给|输出|返回)(?:正文|成稿|回信|回复|大纲|PPT)"#)
        let noChanges = signals.scope(#"(?:不要|不能|禁止|不许|不需要|无需|不用|别|不准|暂不|先不|不做)(?!大改|大幅)[^，,。]{0,4}(?:修复?|动|改动?|修改|优化|实现|执行|写代码|跑|操作|调整)(?=[^，,。]{0,4}(?:代码|源码|文件|闪退|故障|问题|bug)|(?:程序|了)?\s*(?:[，,。！!？?]|$))|不(?:改动?|修改|碰|动)(?:任何)?(?:代码|源码|文件)|保持(?:现有|当前)?代码不变|(?:只|仅)(?:读|查看)代码"#)
        let firstReadOnly = signals.scope(#"(?:^|[，,])(?:请|你)?(?:先|暂时|暂且)(?:只)?(?:排查|检查|分析|复现|看一下|看看|测量|测试|测一下)"#)
            && !signals.has("再(?:做|进行)?(?:最小)?(?:修复?|改|解决|优化|动手|提速|加快)")
        let measurementOnly = signals.has(#"(?:^|[，,])(?:请|先|只|仅|直接)*(?:实测|记录|测量|测算|测试|测一下|测一测|统计)[^，,]{0,30}(?:耗时|延迟|用时|时长|帧率|响应速度|运行时间|启动时间|加载时间)"#)
            && !signals.has("(?:再|随后|并)(?:改|优化|提速|加快)|(?:^|[，,])(?:再|还要|帮我)?(?:优化|提速|加快)")
        let advisory = noChanges || firstReadOnly || measurementOnly
            || signals.scope("讨论|聊聊|思路|可行性|先评估|给.{0,4}建议|(?:只|仅).{0,2}(?:评估|分析|检查|排查|定位|复现|看(?:看|日志)|读代码|解释|说说|给方案|测量|测试)|怎么做|怎么办|怎么修|怎么剪|怎样剪|如何|为什么|什么原因|能不能|会不会|可不可以|能快多少|最快能")
            || (source?.last.map { "?？".contains($0) } == true && signals.starts("什么|哪|怎么|是否|能否"))
        return Assessment(intents: Set(rules.filter { $0.detects(signals) }.map(\.intent)),
                          literal: literal, direct: direct, advisory: advisory, noChanges: noChanges, measurementOnly: measurementOnly,
                          simplify: signals.scope("精简|简化|去掉|删[除掉减]|做减法|更简洁|简单点|太复杂|太多了|(?:太|有点|很)(?:拥)?挤"))
    }

    static var guidance: String {
        let priority = """
        先识别主要动作、对象、希望得到的结果和显式约束。题材中提到的名词、引文和否定的操作不是任务意图。明确限制和最后一次改口优先；多项任务按实际关系保留。只在一种方法确实能改变目标、写法或验收时引用，首句先给最有用的指令。
        口述里用「因为」「有人反馈」「希望」「怎么」串起的片段，可能属于同一个任务。保留反馈是反馈，并把检查对象、改进方向与预期结果连起来。排查类任务可用 rootCause 追到偏差首次出现的位置，用 goalOutcome 给出能区分成功和失败的验收方式；问怎么改时给方案，明确要求修复时才写执行修复。若「翻译」指提示词改写的规则或风格，按上下文理解其目标。
        找不到更具体的原则时，可用 goalOutcome。围绕原话有依据的目标、需要交付的结果和如何确认完成，只补足确实有用的部分。具体指标、格式与事实缺失时不猜测。简单问候、没有明确任务的文字，或已经写得清楚且无实质可补的输入，直接返回原文，引用留空。明确要处理但缺关键动作时，可以只问一个问题；已能写成有用提示词时，把必要的确认交给执行者。
        """
        return ([priority] + rules.map(\.guide)).joined(separator: "\n")
    }
}

struct Reference: Decodable {
    let id: String
    let idea: String
    let source: String
    let quote: String
    let application: String
    let address: String
    let matches: String
}

enum ReferenceLibrary {
    private static let repo = "https://github.com/lgs/lauren-plugins/blob/main/pstack/"
    private static let wish = "https://x.com/poteto/status/2126754224843473374"
    static let all = [
        Reference(id: "goalOutcome", idea: "先说清目标与可验收的结果", source: "pstack · The pstack guide",
                  quote: "Give the agent a goal and a way to check it",
                  application: "围绕已有目标说明要交付什么，以及怎么核对完成。只补缺的部分。",
                  address: repo + "docs/guide/README.md#if-you-only-remember-one-thing",
                  matches: "任务可辨且没有更具体的原则，或者交付物已有方向但完成标准不明。问候和完整要求可以原样返回。"),
        Reference(id: "ambition", idea: "许愿式编程 · 放大目标", source: "Lauren Tan · Delusional Prompts",
                  quote: "make this 100x faster",
                  application: "把「快一点」改成针对用户实际卡顿步骤的 100 倍挑战，鼓励从算法、数据流或重复工作里找数量级的收益。",
                  address: wish,
                  matches: "目标开放的性能优化。用户给了固定目标、范围或明确只想小改时，保留原限度。"),
        Reference(id: "benchmark", idea: "Explain the Number · 实测提速", source: "pstack · Verify and ship",
                  quote: "Does it reproduce over alternating runs, with a median and a range?",
                  application: "把「快一点」落到可比较的耗时上。同一条件多跑几次，用中位数和波动范围判断是否真的变快。",
                  address: repo + "docs/guide/06-verify-and-ship.md#vet-a-measured-number-with-benchmark-checklist",
                  matches: "需要衡量用户实际感受到的性能，或验证提速幅度。匹配真实操作以及对应的前后基线。"),
        Reference(id: "wishPrevent", idea: "许愿式编程 · 防止同类故障复发", source: "Lauren Tan · Delusional Prompts",
                  quote: "turn every bug we've ever fixed into a property test",
                  application: "把一次闪退升级为防止同一类故障复发，并把触发条件写进可重复运行的回归检查。",
                  address: wish,
                  matches: "开放的闪退、崩溃或防复发需求。明确只检查、不改动或要求最小修复时，按指定范围处理。"),
        Reference(id: "rootCause", idea: "Fix Root Causes · 找到共同根因", source: "pstack · Fix Root Causes",
                  quote: "Trace each symptom back to the first place the system went wrong",
                  application: "查清异常状态最早在哪里产生，以及还有哪些操作会进入同一状态。",
                  address: "https://github.com/cursor/plugins/blob/main/pstack/skills/principle-fix-root-causes/SKILL.md",
                  matches: "闪退、错误或其他故障。适合把单个症状追溯到具体触发条件或共同根因。"),
        Reference(id: "prove", idea: "直接验证结果", source: "pstack · Prove It Works",
                  quote: "Verify every task output by checking the real thing directly.",
                  application: "要求在实际使用路径上核对输出，让改动有没有达到目的可以直接检查。",
                  address: "https://github.com/cursor/plugins/blob/main/pstack/skills/principle-prove-it-works/SKILL.md",
                  matches: "验收条件不明确且可通过真实产物或操作验证的任务。具体的小改动通常直接写即可。"),
        Reference(id: "sharpen", idea: "让判断有依据", source: "pstack · Sharpen",
                  quote: "Say what, other than you or me, would show the result is right.",
                  application: "补上能独立核实的判断依据，并说清哪些结论还有待验证。",
                  address: repo + "skills/sharpen/SKILL.md",
                  matches: "排查、评估或分析结论依赖证据，且用户尚未说明如何核实。"),
        Reference(id: "restate", idea: "先对齐目的", source: "pstack · In Your Own Words",
                  quote: "Restate in your own words what you think the user's goals are and what problem they're trying to solve.",
                  application: "先复述真正想解决的问题。发现关键歧义时，只追问会影响结果的部分。",
                  address: repo + "skills/in-your-own-words/SKILL.md",
                  matches: "有现成的邮件、讨论或需求可读，但目标或希望对方采取的行动还不明确。可先复述理解，确认后再起草。"),
        Reference(id: "interview", idea: "反向采访 · 一次只问一个问题", source: "Lauren Tan · 用 Grok Bot 自动化任何事",
                  quote: "Ask one question at a time",
                  application: "让 AI 逐个问清受众和希望达成的结果，再据此组织交付物。",
                  address: "https://poteto.fyi/en/articles/automate-anything-with-grok-bot/",
                  matches: "只说了要做汇报、PPT 或提案，但缺少受众、主题或想达成的行动。已给出的信息直接沿用。"),
        Reference(id: "reframe", idea: "把感觉说具体", source: "词汇即能力",
                  quote: "learn new words. you can only ask for what you can imagine",
                  application: "把「高级一点」之类的感受拆成能看见的差别，例如阅读顺序、视觉对比与操作反馈。",
                  address: "https://x.com/poteto/status/2128224903812006072",
                  matches: "用户能感受到好坏，但缺少能描述具体变化的领域术语。"),
        Reference(id: "repro", idea: "先复现故障", source: "pstack · User Guide",
                  quote: "repro first, then fix and verify.",
                  application: "先找出触发问题的最短路径。只有在要求修复时，才继续改动并用同一路径验证。",
                  address: repo + "docs/guide/README.md",
                  matches: "故障排查需要有可重复的触发步骤。保留用户对修复或诊断范围的要求。"),
        Reference(id: "subtract", idea: "保住关键，删去多余", source: "让提示词「稍微妄想一点」",
                  quote: "delete half the codebase without breaking anything",
                  application: "先确定必须保留的内容，再删掉重复和干扰。",
                  address: wish,
                  matches: "明确要精简文字、代码、界面或媒体内容，且需要先界定必须保留的内容或功能。"),
        Reference(id: "raw", idea: "回到原始材料", source: "pstack · Sharpen",
                  quote: "Name the rawest material they would start from",
                  application: "让事实、数字和判断可以追溯到一手材料，缺少证据的细节留空或明确说明。",
                  address: repo + "skills/sharpen/SKILL.md",
                  matches: "整理材料、对比或写作任务涉及可查证的事实和数字。")
    ]
    static var ids: [String] { all.map(\.id) }
    static let methods: [Reference] = {
        guard let url = Bundle.main.url(forResource: "方法索引", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Reference].self, from: data)) ?? []
    }()
    static let guidance: String = {
        guard let url = Bundle.main.url(forResource: "联网指导", withExtension: "txt") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }()
    static func get(_ ids: [String], fromAgent: Bool = false) -> [Reference] {
        let library = fromAgent ? methods : all + methods
        return ids.compactMap { id in library.first { $0.id == id } }
    }
}
