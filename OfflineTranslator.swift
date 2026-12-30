import Foundation

private extension String {
    func matches(_ pattern: String) -> Bool {
        range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func replacing(_ pattern: String, _ value: String) -> String {
        replacingOccurrences(of: pattern, with: value, options: [.regularExpression, .caseInsensitive])
    }

    /// Match a complete instruction, extracting only the slots needed to rebuild it.
    func rewrite(_ rules: [(String, String)]) -> String? {
        for (pattern, template) in rules {
            let anchored = "^(?:" + pattern + ")$"
            if matches(anchored) { return replacing(anchored, template) }
        }
        return nil
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Local instructions are composed from actions, objects and constraints. There is
/// deliberately no default instruction made from the user's request.
private struct Brief {
    let tasks: [String]
    let limits: [String]
    let focus: String
    var task: String { tasks.joined(separator: "，") }

    init(_ input: String) {
        var tasks: [String] = []
        var limits: [String] = []
        var corrected: [String] = []
        for raw in RewritePolicy.clauses(input) {
            var part = RewritePolicy.stripSpeech(raw).trimmed
            if part.matches(#"^(?:说错了|算了|不对|我是说|而是|改成这样)"#) {
                if !tasks.isEmpty { corrected = tasks }
                tasks.removeAll()
                part = part.replacing(#"^(?:说错了|算了|不对|我是说|而是|改成这样)[：:\s]*"#, "")
            }
            guard !part.isEmpty else { continue }
            if part.matches(#"^(?:不要|别|不能)(?:让它|让这个问题)?再?(?:发生|出现|复发|闪退|崩溃)(?:了|这个闪退|这种情况)?$"#),
               tasks.contains(where: { $0.matches("闪退|崩溃|异常退出") }) {
                // This is the same goal as the preventive repair, not another instruction.
                continue
            }
            if let previous = corrected.last {
                // A correction consisting solely of a new measurement still refers to the old object.
                let measure = #"[0-9零一二两三四五六七八九十百千万.]+\s*(?:倍|毫秒|秒|分钟|ms|%|％)"#
                if part.matches("^" + measure + "(?:就[好行够]|即可)?$"),
                   let range = previous.range(of: measure, options: [.regularExpression, .backwards]) {
                    tasks = Array(corrected.dropLast())
                    part = String(previous[..<range.lowerBound]) + part.replacing("(?:就[好行够]|即可)$","")
                }
                corrected.removeAll()
            }
            if part.matches(#"^(?:也?(?:不要|不能|不改|不动|不碰|别|不许|不含|不做|不推断|不允许|不需要|不用|不得|不准|无需|禁止|暂不|先别|先不|不追问|不提问)|必须|仅限|只允许|保持|保留|原样保留|仍需|确保|前提是|排除|限制|最多|至少|(?:先)?(?:只|仅)(?:给|输出|返回)|总预算)(?!再?(?:发生|出现|闪退|崩溃))|^(?:先直接|先|直接)(?:给|列|输出|返回)(?:正文|草稿|成稿|回信|回复|大纲|PPT)$|(?:不动|别动|不要改|别改|保持不变|别删)$"#) {
                if !limits.contains(part) { limits.append(part) }
            } else if !tasks.contains(part) {
                tasks.append(part)
            }
        }
        self.tasks = tasks
        self.limits = limits
        focus = (tasks + limits).joined(separator: "，")
    }

    /// A hard limit can survive verbatim, but a standalone limit must itself be rewritten.
    private func constraint(_ phrase: String) -> String? {
        phrase.rewrite([
            (#"不(?:要)?改变(.+)|别改变(.+)"#, "保持$1$2不变"),
            (#"不含(.+)"#, "$1不计入预算"),
            (#"不要补充|别补充|不要扩写|别扩写"#, "不得添加新内容"),
            (#"(?:不要|别)降(.+)"#, "$1不得降低"),
            (#"别大改|不要大改"#, "将改动控制在最小范围"),
            (#"(?:也)?(?:不要|别|禁止)(?:再)?复现"#, "不执行复现操作"),
            (#"(?:不要|别|禁止)重构"#, "禁止重构代码"),
            (#"先别做决定"#, "暂缓决策"),
            (#"(?:也)?(?:不要|不能|不许|不得|别|不|先别|先不|暂不)(?:改动|修改|改|动|碰)\s*([a-zA-Z0-9_./-]+)"#, "保持 $1 不变"),
            (#"([a-zA-Z0-9_./-]+)\s*(?:不动|别动|不要改|别改|保持不变)"#, "保持 $1 不变"),
            (#"(?:也)?(?:不要|不能|不许|不得|别|不|先别|先不|暂不)(?:改动|修改|改|动|碰)(.+)"#, "保持$1不变"),
            (#"(.+?)(?:都)?(?:先|暂时)?(?:不动|别动|不要改|别改|保持不变)"#, "保持$1不变"),
            (#"(.+?)别删"#, "保留$1"),
            (#"(?:也)?(?:不要|别|禁止|先别|暂不|不能|不准|不许|不得|不允许|不(?!用|需要))(.+)"#, "不得$1"),
            (#"原样保留(.+)"#, "$1须逐字保留"),
            (#"保留(.+?)的限制"#, "沿用$1的上限"),
            (#"保留(.+)"#, "$1须保留"),
            (#"(?:先直接|先|直接)(?:给|列|输出|返回)(.+)"#, "本轮提供$1"),
            (#"(?:先)?(?:只|仅)(?:给|输出|返回)(.+?)(?:[\s]*(?:别|不要|不)(?:改动|修改|改|动)(.+))"#, "输出仅包含$1，保持$2不变"),
            (#"(?:先)?(?:只|仅)(?:给|输出|返回)(.+)"#, "输出仅包含$1"),
            (#"排除(.+)"#, "统计时剔除$1"),
            (#"总预算\s*(.+)"#, "总花费不超过 $1")
        ])
    }

    func complete(_ action: String?) -> String? {
        if tasks.isEmpty {
            let converted = limits.compactMap(constraint)
            guard !converted.isEmpty, converted.count == limits.count else { return nil }
            return converted.joined(separator: "，") + "。"
        }
        guard let action, !action.isEmpty else { return nil }
        var clauses = [action]
        for limit in limits {
            let detail = constraint(limit) ?? limit
            if !clauses.contains(detail) { clauses.append(detail) }
        }
        return clauses.joined(separator: "，") + "。"
    }

    /// Each independent action must be understood. Never discard an unknown clause,
    /// or paste it in front of a generic checklist to make a result look complete.
    func compose() -> String? {
        if tasks.count == 2, tasks[0] == "复制一份",
           let rename = tasks[1].rewrite([(#"(?:把|将)?它改名为\s*(.+)"#, "创建副本并将副本命名为 $1")]) {
            return rename
        }
        var actions: [String] = []
        for part in tasks {
            guard let fresh = Self.rephrase(part) else { return nil }
            if !actions.contains(fresh) { actions.append(fresh) }
        }
        return actions.joined(separator: "，")
    }

    func clarification() -> String? {
        guard let first = tasks.first else { return nil }
        let context = #"^(?:我|我们)?(?:等会儿?|待会儿?|一会儿?|今天|明天|马上|稍后|之后)?(?:要|得|准备|打算|用来)?(?:发给|交给|给|提交给).+"#
        guard tasks.dropFirst().allSatisfy({ $0.matches(context) }) else { return nil }

        let object = #"(?:这个|这份|这段|这张|那个|那份|那段|那张|一下)?(文件|文档|表格|材料|内容|图片|视频|东西|这件事)"#
        let vagueAction = #"(?:弄一弄|搞一搞|弄|搞|处理|改|调整|改一下|处理一下)(?:一下|下|好|一点)?"#
        if let subject = first.rewrite([
            (#"(?:把|将)?"# + object + #"(?:你)?(?:帮我|给我|帮忙)?"# + vagueAction, "$1"),
            (vagueAction + object, "$1")
        ]) {
            return "你需要我怎么处理\(subject)？"
        }
        if first.matches("^" + vagueAction + "$") { return "你希望我具体做什么？" }
        if first.matches(#"^(?:优化|改善|完善)(?:一下|一点)?$"#) { return "你希望优先改善什么？" }
        return nil
    }

    private static func rephrase(_ part: String) -> String? {
        let instruction = part.replacing(#"^(?:顺便|另外|同时|接着|再帮我|还有就是)(?:\s*帮我)?"#, "")
        return instruction.rewrite([
            // Translation and literal payloads are instructions about material, not an answer.
            (#"翻译(?:一下)?([「“『].+[」”』])(?:成|为)(.+)"#, "用$2准确翻译$1"),
            (#"(?:把|将)?(.+?)逐字(?:翻译成|翻成|译成|翻译为)(.+)"#, "给出$1的$2逐字译文"),
            (#"(?:把|将)?(.+?)(?:翻译成|翻成|译成|翻译为)(.+)"#, "用$2准确翻译$1"),
            (#"(?:翻译|译)成?([^：:]+)[：:]\s*(.+)"#, "将$2译为$1"),
            (#"逐字翻译[：:\s]*(.+)"#, "给出$1的逐字译文"),
            (#"翻译(?:一下)?[：:\s]*(.+)"#, "给出$1的译文"),
            (#"只整理口述|只做转写"#, "仅将口述内容整理为文字"),
            (#"只改错别字"#, "仅纠正错字，保持措辞和句式不变"),
            (#"原样输出|一字不改"#, "逐字返回给定内容"),
            (#"(?:提醒|通知)(.+?)(明天|今天|后天|明早|下周.{1}|今晚|下午|上午|晚上)(.+)"#, "向$1发出提醒，$2记得$3"),
            (#"告诉(.+?)(明天|今天|后天|明早|下周.{1}|今晚|下午|上午|晚上)(.+)"#, "向$1说明$2$3的安排"),
            (#"(明天|今天|后天|明早|今晚)(.+?)提醒(.+)"#, "将提醒安排在$1$2，内容为$3"),
            (#"(?:把|将)?(.+?)(?:的颜色|颜色)?(?:改为|改成|换成|设为|设置为|调成)(.{1,6}色|#[A-Fa-f0-9]{3,8})"#, "将$1的颜色设为$2"),
            (#"(?:把|将)?(.+?)(?:移到|移至|挪到|放到|放在)(.+)"#, "在$2放置$1"),
            (#"(?:把|将)?(.+?)(?:改名为|重命名为|改名叫)(.+)"#, "用$2作为$1的新名称"),
            (#"复制一份"#, "创建一个副本"),
            (#"(?:把|将)?(.+?)(?:改为|改成|换成|设为|设置为|调成|调整为|改到|换为)(.+)"#, "将$1更新为$2"),
            (#"(.+?)的(?:字|文字)(?:也)?太多了?"#, "精简$1的文字"),
            (#"(.+?)的内容(?:也)?太多了?"#, "删减$1的次要内容"),
            (#"(?:我(?:就|只)?想|主要是想|重点是|目标是)?(?:让|使)人(?:一眼(?:就能)?(?:先)?看到|先看到?)(.+)"#, "让用户第一眼看到$1"),
            (#"(?:我(?:就|只)?想|主要是想|重点是|目标是)?(?:让|使)(用户|读者|访客)(?:一眼(?:就能)?(?:先)?看到|先看到?)(.+)"#, "让$1第一眼看到$2"),
            (#"(?:更)?(?:高级|好看|精致)(?:一?点)?|太丑了?"#, "让界面主次分明、风格统一"),
            (#"(?:让|使|把|将)?(.+?)(?:做[得的]?|变得|弄得|看上去|看起来|再)?(?:更|有点|太)?(?:高级感|高级|好看|精致|丑了?|难看|美观|有质感)(?:一?点|一些|点儿)?"#, "提升$1的视觉层次和质感"),
            (#"(.+?)(?:太复杂了?|太多了?|(?:也太|有点|太|很)(?:拥)?挤了?|更简洁|简单点)"#, "减少$1中的冗余信息"),
            (#"(?:把|将)?(.+?)(?:精简|简化)(?:一下|一点)?"#, "删去$1中的冗余内容"),
            (#"(?:精简|简化)(?:一下)?(.+)"#, "压缩$1，突出必要信息"),
            (#"(?:帮忙)?(?:润色|改写|改一改|优化一下表达)(?:一下)?(.+)"#, "重写$1，让措辞更自然准确"),
            (#"(?:把|将|让)?(.+?)(?:说得|写得|改得|变得)(?:更)?(?:自然|通顺|口语化)(?:一些|一?点)?"#, "用自然流畅的口语重新表达$1"),
            (#"(?:把|将|让)?(.+?)(?:说得|写得|改得|变得)?(?:更)?(?:吸引人|有吸引力|抓人)(?:一些|一?点)?"#, "重写$1，开头就点出读者最关心的事"),
            (#"(?:字数|篇幅)(?:不要超过|不超过|限制在|控制在)\s*(.+?)(?:内|以内)?"#, "全文以 $1 为上限"),
            (#"(?:把|将)(.+?(?:界面|页面|主页|首页|布局|交互|UI))(?:改|优化|改进)(?:一下|好)?"#, "重新梳理$1的视觉层次和操作顺序"),
            (#"(?:把|将)(.+?)(?:润色|改写|修改|优化)(?:一下|好)?"#, "改进$1的表达和结构"),
            (#"写(?:一)?个(.*?)脚本(?:来|用于)?把(.+?)(?:批量)?重命名"#, "编写$1脚本，为$2批量重命名"),
            (#"写(?:一)?个(.*?)脚本(?:来|用于)?(.+)"#, "编写能$2的$1脚本"),
            (#"写一封给(.+?)的(.+?)邮件"#, "以$2为目的，起草一封发给$1的邮件"),
            (#"(?:写|做)(一篇|一条|一个|一段)(.+?)文案"#, "为$2撰写$1文案"),
            (#"(?:写|撰写)(一篇|一条|一段|一封|一份)关于(.+?)的(.+)"#, "以$2为主题，撰写$1$3"),
            (#"(?:主题|话题|中心)(?:是|为|[:：])(.+)"#, "内容围绕$1展开"),
            (#"(?:写|拟|起草|撰写)(?:一下)?(.+)"#, "起草$1"),
            (#"(?:给|为)(.+?)(?:想|取|起)(.+?)(?:名字|名称)"#, "为$1提供$2候选名称"),
            (#"(?:想|取|起)(.+?)(?:名字|名称)"#, "给出$1风格各异的候选名称"),
            (#"(?:做|设计|搭建|创建)(一?个)好看(?:一?点)?的(.+)"#, "设计$1视觉风格协调的$2"),
            (#"(?:整理)(?:一下)?(.+)"#, "按主题梳理$1"),
            (#"(?:对比|比较)(?:一下)?(.+)"#, "列出$1的关键差异"),
            (#"(?:核实|核对|审查|查证)(?:一下)?(.+)"#, "对照原始材料验证$1"),
            (#"(?:分析|调研|研究|调查|复盘)(?:一下)?(.+)"#, "梳理$1的关键事实并提炼结论"),
            (#"(?:总结|概括|归纳)(?:一下)?(.+)"#, "提炼$1的核心要点"),
            (#"(?:只|先|仅)?(?:讨论|聊聊|评估)(?:一下)?(?:如何|怎么)(.+)"#, "先比较几种能$1的方案及其取舍"),
            (#"(?:只|先|仅)?(?:讨论|聊聊|评估)(?:一下)?(?:要不要|是否要|是否)(.+)"#, "先权衡$1的利弊"),
            (#"(?:只|先|仅)?(?:讨论|聊聊|评估)(?:一下)?(.+)"#, "先梳理$1的可行方案和取舍"),
            (#"(?:如何|怎么|怎样|能不能)(.+)"#, "说明实现$1的可行步骤"),
            (#"(?:解释|讲解|介绍)(?:一下)?(.+)"#, "用通俗的语言说明$1"),
            (#"(?:看一?看|查一查|检查)(?:一下)?(?:哪里|哪儿)出了问题"#, "标出异常之处并解释判断依据"),
            (#"(?:检查|排查|看一?看|看一下)(?:一下)?(.+?)(?:有没有不合理的地方|有什么坑|有什么风险|有哪些问题|有没有问题)"#, "审查「$1」的潜在风险，逐项指出依据、可能影响和修改建议"),
            (#"(?:检查|排查|看一?看|看一下)(?:一下)?(.+)"#, "找出$1中需要关注的问题并给出依据"),
            (#"(?:修复|修好|解决|修一下)(?:一下)?(.+)"#, "定位并消除$1的根因"),
            (#"(?:优化|改善|改进|调整|完善|修改|改)(?:一下|一点)?"#, "先找出当前最影响使用体验的问题，再针对它做改进"),
            (#"(?:优化|改善|改进|调整|完善|修改|改)(?:一下)?(.+)"#, "找出$1最需要改进的地方并调整"),
            (#"(?:删掉|去掉|删除|移除)(?:一下)?(.+)"#, "清除$1，保留其他部分"),
            (#"(?:给|为)?(.+?)(?:加上|新增|增加|添加|加(?!快|速|载))(一个|一条|个)?(.+)"#, "在$1中加入$2$3"),
            (#"(?:帮忙)?(?:找|查找|搜索|搜)(?:一下)?(.+)"#, "检索与$1相关的信息"),
            (#"(.+?人)去(.+?)([0-9一二两三四五六七八九十]+天)"#, "为$1规划$2$3行程"),
            (#"(?:把|将)?(.+?)(?:加速到|加快到|加速至)\s*(.+?倍)"#, "按原速的 $2 播放$1"),
            (#"(?:把|将)?(.+?)(?:加快|加速|提速|变快|快)(?:一?点|一?些|一下)?"#, "加快$1的节奏"),
            (#"(?:加快|加速|调快)(?:一下)?(.+)"#, "提高$1的播放速度"),
            (#"(.+?)太慢了?"#, "缩短$1所需的时间"),
            (#"(.+?)(?:慢一点|慢一些)"#, "放缓$1的节奏")
        ])
    }
}

private extension Brief {
    func reply() -> (draft: String, recipient: String?, subject: String, form: String, details: [String], hasPurpose: Bool)? {
        guard let original = tasks.first else { return nil }
        let languageRange = original.range(of: MatchingPolicy.languagePrefix, options: .regularExpression)
        let language = languageRange.map { String(original[$0].dropFirst()).trimmed }
        let first = languageRange.map { String(original[$0.upperBound...]) } ?? original
        let lead = #"(?:我(?:们)?(?:需要|准备|得|要)|可以帮我|能帮我|直接|先)*(?:(?:我(?:们)?)?(?:该|要)?(?:怎么|如何|怎样))?"#
        let action = #"(?:回复|回覆|答复|回应|回)(?:一下|下|一封|封|一条|条|一?个)?"#
        let medium = #"(?:电子邮件|电邮|邮件|来信|信件|微信(?:消息)?|私信|短信|消息|留言|评论)"#
        let named = lead + #"(?:给|向)(.{1,20}?)"# + action + #"\s*("# + medium + #")?(.*)"#
        let plain = lead + action + #"(.*?"# + medium + #")(.*)"#
        let reverse = #"(.*?"# + medium + #")(?:我|我们)?(?:该|要|可以)?(?:怎么|如何|怎样)"# + action + #"\s*"#
        let person = lead + action + #"(.{1,16}?)(?:[：:]\s*(.*))?"#
        guard let subject = first.rewrite([(named, "$2"), (plain, "$1"), (reverse, "$1"), (person, "")]),
              let remainder = first.rewrite([(named, "$3"), (plain, "$2"), (reverse, ""), (person, "$2")]) else { return nil }
        let recipient = first.rewrite([(named, "$1")]) ?? (subject.isEmpty ? first.rewrite([(person, "$1")]) : nil)
        let reference = subject.isEmpty ? "对方的原话" : subject
        let form = subject.matches("邮件|电邮|来信|信件") ? "回信" : "回复"
        let base = recipient.map { "为\($0)拟一份\(form)" } ?? "根据\(reference)拟好\(form)"
        let details = ([remainder.replacing(#"^[：:，\s]+"#, "")] + tasks.dropFirst()).filter { !$0.isEmpty }
        let intent = #"^(?:要|务必|请|先)?(?:说|告诉|告知|说明|表示|确认|同意|拒绝|接受|婉拒|答应|道歉|致歉|致谢|感谢|邀请|请对方|让对方|约|问|目的|主要是|我想让|我希望)"#
        let hasPurpose = details.contains { $0.matches(intent) }
        let instructions = (language.map { ["全文使用\($0)"] } ?? []) + details.map { detail in
            detail.rewrite([
                (#"(?:要|请)?(?:说|告诉|告知|说明)(?:对方|收件人|客户)?(?:[：:]\s*)?(.+)"#, "正文需要传达：$1"),
                (#"(?:语气|措辞)(?:请|要)?(?:稍微)?(.+?)(?:一点儿?|点)?"#, "措辞保持$1"),
                (#"(确认|同意|接受|拒绝|婉拒|答应|感谢|致歉|邀请|询问)(.+)"#, "在回信中就$2表达$1")
            ]) ?? detail
        }
        return (([base] + instructions).joined(separator: "。"), recipient, reference, form, instructions, hasPurpose)
    }

    func presentation() -> (draft: String, name: String, known: [String], audience: Bool, outcome: Bool)? {
        guard let first = tasks.first else { return nil }
        let lead = #"(?:可以帮我|能帮我|我(?:们)?(?:需要|准备|要|得)|需要|直接|先)*"#
        let create = #"(?:制作|准备|设计|生成|策划|拟|列|写|出|做|组织|筹备|搭|梳理)(?:一下|下)?\s*(?:一?(?:个|份|套|次|场))?\s*"#
        let medium = #"PPT(?![A-Za-z0-9_])|幻灯片|演示文稿|演示稿|汇报稿|提案|演讲稿|讲稿|演讲|讲座|路演|答辩|述职|分享会|宣讲|汇报(?!\s*(?:PPT|幻灯片|演示文稿|演示稿))"#
        let deliverable = #"(.*?(?:"# + medium + #")(?:\s*大纲)?)(.*)"#
        let named = lead + #"(?:给|为|面向)(.+?)"# + create + deliverable
        let plain = lead + create + deliverable
        guard let base = first.rewrite([(named, "为$1组织$2"), (plain, "组织$1")]),
              let name = first.rewrite([(named, "$2"), (plain, "$1")]),
              let remainder = first.rewrite([(named, "$3"), (plain, "$2")]) else { return nil }
        let namedAudience = first.rewrite([(named, "$1")])
        let details = ([remainder.replacing(#"^[：:，\s]+"#, "")] + tasks.dropFirst()).filter { !$0.isEmpty }
        let context = details.joined(separator: "，")
        let audience = namedAudience != nil || context.matches(#"(?:听众|受众|对象|观众)(?:是|为|[：:])|(?:讲|汇报|展示)给|(?:给|向|面向).{1,20}(?:汇报|讲|展示)"#)
        let outcome = context.matches(#"(?:目的|目标|诉求)(?:是|为|[：:])|(?:为了|争取|申请|促使|说服|希望|让|请).{1,26}(?:批准|同意|决定|了解|做出|采取|行动|签字|确认|通过|支持)|(?:申请|争取).{1,16}(?:经费|预算|立项|资源|支持)"#)
        let instructions = details.map { detail in
            detail.rewrite([
                (#"争取(?:听众|对方|老板|领导)?批准(.+)"#, "向听众说明为什么应当批准$1"),
                (#"(申请|争取)(.+)"#, "围绕如何获得$2组织论证"),
                (#"(?:目的|目标|诉求)(?:是|为|[：:])(.+)"#, "汇报要达成的结果是$1"),
                (#"(?:主题|话题)(?:是|为|[：:])(.+)"#, "围绕$1组织汇报内容"),
                (#"(?:听众|受众|对象|观众)(?:是|为|[：:])(.+)"#, "面向$1开展汇报")
            ]) ?? detail
        }
        let known = namedAudience.map { ["听众是\($0)"] } ?? []
        return (([base] + instructions).joined(separator: "。"), name.replacing(#"\s*大纲$"#, ""), known + instructions, audience, outcome)
    }

    func planning() -> (draft: String, name: String, known: [String], questions: [String])? {
        guard let first = tasks.first else { return nil }
        let action = #"(?:可以帮我|能帮我|我(?:们)?(?:需要|准备|要|得)|需要|直接|先)*(?:制定|制订|拟定|规划|策划|安排|设计|做|写|准备|筹备|组织|举办|办|列|出|弄)(?:一下|下)?\s*(?:一?(?:个|份|套|场|次))?\s*"#
        let object = #"(.*?(?:计划|规划|方案|培训|活动|发布会|课程|旅程|行程|路线|旅行|会议|工作坊))(.*)"#
        let scheduled = #"(这个月|下个月|本月|下月|本周|下周|今年|明年|明天|后天)(?:我|我们)?(?:想|打算|准备)?(?:办|举办|组织|开展|安排|筹划|策划)(?:一?(?:个|份|套|场|次))?"# + object
        let delegated = #"(?:为|给)(.{1,20}?)"# + action + object
        guard let name = first.rewrite([(delegated, "$2"), (action + object, "$1"), (scheduled, "$2")]),
              let after = first.rewrite([(delegated, "$3"), (action + object, "$2"), (scheduled, "$3")]) else { return nil }

        let time = first.rewrite([(scheduled, "$1")])
        let recipient = first.rewrite([(delegated, "$1")])
        let actionableDetails = tasks.dropFirst().filter { !$0.matches(#"^(?:规划|策划|安排|设计)(?:一下|下)?$"#) }
        let details = ([after.replacing(#"^[：:，\s]+"#, "")] + actionableDetails).filter { !$0.isEmpty }
        let context = ([name] + details + limits).joined(separator: "，")
        let outcome = context.matches(#"(?:目的|目标|预期)(?:是|为|[:：])|为了|以.+为目标|希望.{0,20}(?:达到|完成|学会|提升|掌握|能)|让.{0,20}(?:会|能|学会|掌握)"#)
        let audience = context.matches(#"(?:新员工|入职|团队|组内|部门|学生|初学者|学员|客户|同事|家人|小朋友|亲子)|(?:参与者|对象|受众|听众|人数)(?:是|为|[:：])|(?:给|为|面向).{1,16}(?:安排|设计|参加|开展)|[0-9一二三四五六七八九十]+\s*(?:个人|人|名)"#)
        let boundary = time != nil || context.matches(#"预算|上限|资源|期限|截止|天内|周内|月内|每天|每周|本周|下周|本月|下月|[0-9零一二两三四五六七八九十百]+\s*(?:分钟|小时|天|周|个月|元)"#)
        var questions: [String] = []
        if !outcome { questions.append("希望最终达成什么结果") }
        if !audience { questions.append("哪些人会参与或使用这个方案") }
        if !boundary { questions.append("有哪些时间、预算或资源限制") }

        let knownTime = time.map { ["时间安排在\($0)"] } ?? []
        let knownRecipient = recipient.map { ["方案供\($0)使用"] } ?? []
        let known = knownTime + knownRecipient + details.map { detail in
            detail.rewrite([
                (#"(?:目的|目标|预期)(?:是|为|[:：])(.+)"#, "预期成果是$1"),
                (#"(?:参与者|对象|受众)(?:是|为|[:：])(.+)"#, "面向$1设计"),
                (#"(?:总)?预算(?:是|为|[:：])?(.+)"#, "资金预算为$1"),
                (#"每天(.+)"#, "按每日$1安排"),
                (#"每周(.+)"#, "按每周可用的$1安排")
            ]) ?? detail
        }
        let draft = (["为\(name)给出分阶段的行动安排"] + known).joined(separator: "。")
        return (draft, name, known, questions)
    }

    func baselineMeasurement() -> String? {
        let measure = #"(?:先|只|仅)?(?:实际)?(?:测量|测一下|测下|测试|测|记录|统计|采集|量化)(?:一下|下)?(?:现在|当前)?"#
        let metric = #"(.*?(?:耗时|延迟|吞吐量|帧率|内存占用|CPU 占用|(?:启动|加载|执行|响应|运行)时间).*)"#
        let requestedMetrics = tasks.compactMap { $0.rewrite([(measure + metric, "$1")]) }
        guard requestedMetrics.count == 1, let requested = requestedMetrics.first else { return nil }
        if tasks.count == 1 { return "实测并记录当前\(requested)" }

        let observations = tasks.filter { $0.rewrite([(measure + metric, "$1")]) == nil }
        let symptom = #"(?:现在|目前)?(.+?)(?:有点|很|太)?(?:卡顿|卡|响应慢|慢)(?:了|明显)?"#
        guard observations.count == 1, let affected = observations.first?.rewrite([(symptom, "$1")]) else { return nil }
        let target = requested.matches("^(?:耗时|延迟|吞吐量|帧率|内存占用|CPU 占用)$") ? affected + requested : requested
        return "实测并记录当前\(target)"
    }

    func goalOutcome() -> (goal: String, check: String)? {
        guard let first = tasks.first else { return nil }
        let assess = #"(?:这次|现在)?(?:要|想|先|麻烦)?(?:看一看|看看|看一下|看下|确认|判断|评估|核实)"#
        if let goal = first.rewrite([
            (assess + #"(.+?)够不够"#, "判断$1是否满足需求"),
            (assess + #"(.+?)能不能接受"#, "评估$1是否可以接受"),
            (assess + #"(.+?)合不合适"#, "判断$1是否合适"),
            (assess + #"(.+?)是否(.+)"#, "依据现有资料核对$1是否$2")
        ]) {
            let check: String
            if tasks.count == 1 {
                check = "给出明确结论和判断依据；信息不足时，指出还缺哪项关键信息。"
            } else if tasks.count == 2, let deliverable = tasks[1].rewrite([
                (#"(?:最后|最终|完成后)(?:请)?(?:用|给出?|输出|写|回答|说)(?:我)?([^，。]{0,16}结论)"#, "$1")
            ]) {
                let format = deliverable.rewrite([(#"一句(?:话)?(.+)"#, "用一句话给出$1")]) ?? "给出" + deliverable
                check = "依据现有信息\(format)；如果证据不足，明确说暂无法判断。"
            } else {
                return nil
            }
            return (goal, check)
        }

        let context = tasks.dropFirst().compactMap(Self.contextualDetail)
        guard context.count == tasks.count - 1 else { return nil }
        let workflow = #"(?:梳理|理一理|理顺|捋一下|盘点|拆解|整理|设计)(?:一下|一遍)?(.{2,60}(?:流程|步骤|事项|安排|交接|待办|方案).{0,10})"#
        if let subject = first.rewrite([(workflow, "$1")]) {
            let goal = (["把\(subject)整理成可执行的步骤"] + context).joined(separator: "。")
            return (goal, "按实际顺序交代每一步的动作。标出已知的前置条件和做完的标志，缺信息的地方单独注明。")
        }
        let formats = [
            ("核对清单|任务清单|清单|待办表", "每项写清要做什么、怎样算完成。已知的负责人和截止时间照录。"),
            ("对照表|表格", "每行对应一条原始信息，同类内容用一致的列名，缺失值明确标出。"),
            ("提纲|大纲", "逐项写清每一部分要讲什么，以及它如何服务于主题。"),
            ("操作说明|使用说明|说明文档", "按实际操作顺序列步骤，并写清看到什么结果表示操作成功。")
        ]
        let action = #"(?:准备|制定|制作|列出|整理|列|做|写|生成)(?:一?(?:份|个|张|套))?\s*"#
        for (names, check) in formats {
            let artifact = "(" + names + ")"
            let subject = #"((?!(?:一?[份个张套]|这个|那个|它)\s*(?:"# + names + #")$).{2,}?)(?:的)?\s*"#
            if let goal = first.rewrite([
                (#"(?:把|将)(.+?)(?:整理|归纳|汇总|做)(?:成|为)(?:一?(?:份|个|张|套))?\s*"# + artifact, "以$1为内容，交付$2"),
                (#"(?:给|为)(.+?)"# + action + artifact, "围绕$1交付$2"),
                (action + subject + artifact, "围绕$1交付$2")
            ]) {
                return (([goal] + context).joined(separator: "。"), check)
            }
        }
        return nil
    }

    private static func contextualDetail(_ text: String) -> String? {
        if let feedback = text.rewrite([
            (#"(?:因为|由于)?(?:据)?[^，。]{0,16}?(?:用户|客户|同事|读者|测试人员|使用者|人)(?:都|也|已经|们)?(?:反馈|反映|提到|发现|说)[：:\s]*(.+)"#, "$1")
        ]) {
            let reported = feedback.matches("^(?:发什么返[回还]什么|发什么回什么|输入什么(?:就)?返回什么|直接返回原文|原样返回)$")
                ? "输出都与原文相同" : feedback
            return "反馈提到：\(reported)"
        }
        return text.rewrite([
            (#"(?:因为|由于|原因是|背景是|背景[：:]|目前|现在|现状是|现状[：:])\s*(.+)"#, "当前情况是：$1"),
            (#"(?:尽量(?:能够|能)?|希望(?:最终|能够|能)?|期望(?:能)?|最好(?:能)?|目标(?:是|[：:]))\s*(.+)"#, "期望结果是：$1"),
            (#"(?:用来|用于|用途(?:是|[：:])|目的是|为了)\s*(.+)"#, "用途是：$1"),
            (#"(?:为避免|避免|防止)(.+)"#, "需要防止的情况是：$1"),
            (#"(?:如何|怎么|怎样)(.+)"#, "提出$1的具体方案"),
            (#"(?:最后|最终|完成后)(?:请)?(?:用|交付|提供|给出?|输出|写|列出)(?:我)?\s*(.+)"#, "交付内容为：$1"),
            (#"(?:请)?(?:想知道|想弄清|帮我查明|检查(?:一下|下)?|排查(?:一下|下)?|分析(?:一下|下)?)?(?:是)?(?:什么问题|什么原因|怎么回事|问题在哪|原因)"#, "说明问题出现的原因")
        ])
    }

    func contextualReview(noChanges: Bool) -> (goal: String, evidence: String, evidenceID: String, verification: String, repair: Bool)? {
        let header = tasks.first?.matches("^(?:bug *修复|修复 *bug|故障修复|问题修复)$") == true
        let reviewTasks = header ? Array(tasks.dropFirst()) : tasks
        guard let first = reviewTasks.first else { return nil }
        let reviewAction = #"(?:先|再|只|仅)?(?:排查并修复|查明并修复|检查|排查|看一看|看看|看|查|分析|评估|审查|核对|核实)(?:一下|下)?\s*(.{2,90})"#
        guard let subject = first.rewrite([(reviewAction, "$1")]) else { return nil }
        let details = reviewTasks.dropFirst().compactMap(Self.contextualDetail)
        guard !details.isEmpty, details.count == reviewTasks.count - 1 else { return nil }
        let planOnly = limits.contains { $0.matches("^(?:先)?(?:只|仅)(?:给|输出|返回).*(?:方案|建议)") }
        let repair = !noChanges && !planOnly && (header || first.matches("^(?:先)?(?:排查|查明)并修复"))
        let diagnostic = repair || details.contains { $0.hasPrefix("反馈提到") || $0.matches("卡住|没反应|报错|偏差|故障|填错|说明问题出现的原因") }
        let action = repair ? "找出并修复「\(subject)」中的问题" : "核查「\(subject)」"
        let evidence: String
        let verification: String
        if diagnostic {
            evidence = planOnly
                ? "说明如何用现有样例对照预期与实际结果，并定位偏差最早出现的环节。"
                : "先用现有样例复现，记录预期和实际结果，沿流程找到偏差最早出现的环节，给出判断依据。"
            verification = repair
                ? "修复根因后，用原样例和正常用例做回归测试，报告修复前后的结果。"
                : "列出能区分成功和失败的验收用例及预期结果。"
        } else {
            evidence = "先从原始材料核对事实，把确认的结论和待核实的判断分开。"
            verification = "检查交付内容是否逐项对应已有依据，并遵守指定格式。"
        }
        return (([action] + details).joined(separator: "。"), evidence, diagnostic ? "rootCause" : "raw", verification, repair)
    }

    func mediaCut() -> (goal: String, open: Bool)? {
        let duration = #"([0-9零〇一二两三四五六七八九十百千半]+(?:[.．][0-9]+)?\s*(?:小时|分钟|秒|分)(?:\s*[0-9零〇一二两三四五六七八九十百半]+\s*(?:分钟|秒))?(?:左右|以内|以下|之内|内)?|[0-9]{1,2}[:：][0-9]{2})"#
        let cap = #"(?:(?:剪辑|剪短|剪|裁剪|裁短|缩短|缩减|压缩|压短|压|裁)(?:到|至|成|为)|控制在|限制在)\s*"#
        let media = #"(?:把|将|让)?\s*(.+?)(?:的?(?:时长|片长))?"#
        let target = cap + duration + #"(?:的?(?:短片|版本|成片|视频))?"#
        let precise = [
            (media + target, "将$1的时长控制在$2"),
            (media + #"(?:剪短|缩短|裁短|缩减|减少|删减)\s*"# + duration, "从$1中剪去$2的内容"),
            (media + #"(?:剪掉|剪去|裁掉|截掉)\s*"# + duration, "从$1剪除$2"),
            (#"(?:把|将)?(.+?)(?:剪掉|剪去|裁掉|截掉|删掉|去掉)"#, "剪除$1"),
            (#"(?:剪掉|剪去|裁掉|截掉|删掉|去掉)(.+)"#, "剪除$1")
        ]
        let flexible = [
            (media + #"(?:剪短|裁短|压短|缩短|剪得更?短|剪得更?紧凑|剪紧凑)(?:一点儿?|点儿?|一些|一截|一下|些)?"#, "$1"),
            (#"(?:缩短|压缩|精简|精剪|剪短|删减)(?:一下)?(.+?)(?:的?(?:时长|片长))?"#, "$1"),
            (#"(.+?)(?:的?(?:时长|片长))?(?:太长了?|有点长|太拖沓了?)"#, "$1")
        ]
        var goals: [String] = []
        var openSubject: String?
        for phrase in tasks {
            let task = phrase.replacing(#"^(?:请(?:你)?|先)?(?:只想看看|只想知道|先说说|告诉我)?(?:如何|该怎么|怎么|怎样)"#, "")
            if let goal = task.rewrite(precise) {
                goals.append(goal)
            } else if let subject = openSubject, let limit = task.rewrite([(target, "$1")]) {
                goals.append("将\(subject)的时长控制在\(limit)")
                openSubject = nil
            } else if let subject = task.rewrite(flexible), openSubject == nil || openSubject == subject {
                openSubject = subject
            } else if let additional = Self.rephrase(task) {
                goals.append(additional)
            } else {
                return nil
            }
        }
        if let subject = openSubject { goals.insert("缩短\(subject)的时长", at: 0) }
        guard !goals.isEmpty else { return nil }
        return (goals.joined(separator: "，"), openSubject != nil)
    }

    /// Strip only words accounted for by the performance recipe. A measured goal
    /// takes precedence over an aspirational one, even after a spoken correction.
    func performance(review: Bool, modest: Bool) -> (goal: String, measured: Bool)? {
        var scope: String?
        var target: String?
        var baseline: String?
        let number = #"(?:[0-9][0-9,]*(?:[.．][0-9]+)?|[零一二两三四五六七八九十百千万亿半]+)"#
        let unit = #"\s*(?:倍|[x×]|%|％|毫秒|分钟|秒|ms|sec|s|帧|fps)"#
        let metric = number + unit
        for part in tasks {
            var subject = part.replacing(#"^(?:先|只想|只要|只需|就想|只|仅|评估|讨论|看看|检查|分析|了解|如何|怎么|能不能|让|把|将|使|这个|这款|那个|一下|尽量|尽可能|稍微|小幅|尝试|试一试|试试|试|优化一下|提高一下|提高|提升|缩短|加快一下|加快|提速|加速)+"#, "")
            if let measurement = subject.range(of: "(?:从\\s*" + metric + "\\s*(?:降低到|降到|缩短到|减到|到)\\s*)?(?:至少|最多|不超过|少于|不高于|低于|小于|大于|超过|约)?\\s*" + metric + "(?:以内|以下|以上|内)?", options: [.regularExpression, .caseInsensitive]) {
                let amount = String(subject[measurement]).trimmed
                let relative = part.matches(#"(?:缩短|降低|减少|提升|提高|节省)\s*"# + metric)
                let qualifier = relative && !amount.matches("[倍×x]") ? (part.matches("提高|提升") ? "提高" : "减少") : ""
                if !amount.hasPrefix("从") && part.matches(#"(?:现在|目前|需要|要|耗时|用了)\s*"# + metric)
                    && !part.matches("目标|降到|降至|缩短到|减到|控制|以内") {
                    baseline = amount
                } else {
                    guard target == nil || target == qualifier + amount else { return nil }
                    target = qualifier + amount
                }
                subject.removeSubrange(measurement)
                if baseline != nil { subject = subject.replacing(#"(?:现在|目前|需要|要|用了)\s*$"#, "") }
            }
            // Generic speech and redundant restatements do not create extra goals.
            let filler = #"(?:程序|软件|应用|这个|那个|这款|现在|目前|它|然后|就是|感觉|希望|帮我|给我|想让|只想|只要|一点儿|一点|一下|一些|有点儿|有点|非常|实在|特别|一直|老是|还是|真的|稍微|小幅|就好|就够|即可|就行|运行速度|运行起来|运行|执行时间|耗时|时间|速度|性能|延迟|提上去|提起来|提一提|变得|更流畅|流畅|顺畅|优化|改善|提高|提升|加快|加速|提速|更快|快|慢|卡顿|卡|缓慢|变快|问题|尽可能|可以|大概|估计|估算|估|能|多少|太|很|再|了|把|让|的|得|地|点|些|并|到|至|\s)"#
            if subject.matches("^" + filler + "*$") { continue }
            subject = subject.replacing(#"(?:的?运行速度|运行起来|运行|执行|跑得|的?速度|性能|卡顿|缓慢|有点|特别|非常|实在|太|很|稍微|小幅|更快|加快|加速|变快|提速|慢|卡|快|提高|提升|优化|缩短|降低|降|减少|控制|压缩|时长|耗时|时间|一下|一点儿?|一?些|可以|能|多少|起来|了|到|至|的时候|期间|时|的|\s)+$"#, "").trimmed
            if subject.isEmpty || subject.matches("^" + filler + "*$") { continue }
            guard !subject.matches(#"不要|不改|不对|不过|只是|而是|^先|^只|^帮我|^请|[：:]|慢了|卡了"#),
                  scope == nil || scope == subject else { return nil }
            scope = subject.replacing(#"的(加载|启动|响应|导出|导入)$"#, "$1")
        }
        let step = scope.map { "「\($0)」" } ?? "用户卡住的那一步"
        if let target {
            let name = scope.map { $0.last?.isASCII == true ? $0 + " " : $0 } ?? "程序"
            let goal: String
            if target.matches("^从") {
                goal = "将\(name)耗时" + target.replacing(#"^从\s*"#, "从 ").replacing(#"\s*(降到|降低到|缩短到|减到|到)\s*"#, "压缩至 ")
            } else if target.matches("[倍x×]") {
                goal = "让\(name)的处理速度达到当前的 \(target)"
            } else if target.matches("^减少|^提高") {
                let metric = focus.matches("提高|提升") ? "速度" : "耗时"
                goal = "使\(name)\(metric)\(target)"
            } else {
                goal = "将\(name)耗时控制在 \(target)" + (target.matches("内|以下|以上|低于|少于|不超过|至少|最多") ? "" : "以内")
            }
            let basis = baseline.map { "以当前耗时 \($0) 为基准，" } ?? ""
            return (basis + (review ? "评估「\(goal)」的可行性" : goal), true)
        }
        let basis = baseline.map { "以当前耗时 \($0) 为基准，" } ?? ""
        if review { return (basis + "先评估\(scope ?? "程序")的提速空间", false) }
        if modest { return (basis + "以小幅调整缩短\(scope ?? "程序运行")的耗时", false) }
        return (basis + "把\(step)加速 100 倍", false)
    }

    func fault(prevent: Bool, fix: Bool, logsOnly: Bool) -> String? {
        let symptoms = #"闪退|崩溃|崩了|异常退出|突然退出|自动退出|报错|报了错|出错|卡死|死机|黑屏|白屏|打不开|无响应|没反应|故障|错误码|bug\b|crash|exception"#
        var event: String?
        var scope: String?
        var afterAction = false
        for part in tasks {
            if part.matches(#"^(?:别|不要|不让|不再|避免|防止)(?:让它|让这个问题)?再?(?:发生|复发|出现)(?:了)?$"#) { continue }
            if part.matches(#"^(?:你)?(?:先|只)?(?:看看|看一下|查查|查一下|检查|排查|定位)(?:到底)?(?:是)?(?:哪儿|哪里|哪个环节)(?:出了?问题|有了?问题|出了?错)$"#) { continue }
            var topic = part
            if let match = part.range(of: symptoms, options: [.regularExpression, .caseInsensitive]) {
                let symptom = String(part[match])
                guard event == nil || event == symptom else { return nil }
                event = symptom
                // Strip the symptom before considering the action or the trigger.
                topic.removeSubrange(match)
            }
            topic = topic.replacing(#"^(?:能不能|能否|是否|可不可以|先|再|仅|只|就|处理|排查|检查|定位|复现|分析|查看|查|看一看|看看|看|一下|每次|每回|彻底|修复|解决|修好|这个|那个|这次|这款|软件|程序|应用|让|把|将|为什么|是什么|怎么|如何)+"#, "")
            topic = topic.replacing(#"(?:检查|一下|这个|这次|怎么|如何|为什么|原因|日志|问题|故障|现象|不要再发生|不要发生|防止|避免|不再|发生|出现|解决|处理|改好|修复|修好|修|复现|最小改动|最小|优化下?|的时候|期间|时|一直|突然|老是|总是|(?<=时)总|经常|再|又|就|会|的|并|了|掉|\s)+$"#, "").trimmed
            let timing = #"(?:之后|以后|后)(?:这个|该)?(?:应用程序|应用|程序|软件|系统)?$"#
            if topic.matches(timing) {
                afterAction = true
                topic = topic.replacing(timing, "").trimmed
            } else {
                topic = topic.replacing(#"(?:的时候|期间|时)(?:这个|该)?(?:应用程序|应用|程序|软件|系统)$"#, "").trimmed
            }
            if topic.isEmpty { continue }
            guard !topic.matches("不对|^别|^不要|^只|^先|帮我|错误地"), scope == nil || scope == topic else { return nil }
            scope = topic
        }
        guard let event else { return nil }
        let trigger = scope.map { "「\($0)」\(afterAction ? "后" : "时")的" } ?? ""
        if prevent {
            return trigger.isEmpty ? "让这类闪退以后都不再发生" : "修复\(trigger)闪退，防止同类问题复发"
        }
        if logsOnly { return "仅依据\(scope ?? "")\(event)日志判断故障原因" }
        if !fix { return "查明\(trigger)\(event)由什么触发" }
        let minimal = focus.matches("最小|别大改|不要大改|只修|仅修")
        let first = focus.contains("先复现") ? "先复现故障，再" : ""
        return first + (minimal ? "以最小改动" : "") + "排除\(trigger)\(event)问题"
    }
}

enum OfflineTranslator {
    private static let speedCheck = "用相同输入和环境实测改动前后的完整耗时"
    private static let skipWork = "找出哪些工作能整段省掉。"
    private static let speedMethod = skipWork + speedCheck + "，核对输出正确，报告实际提速倍数。"
    private static let rootCause = "找出所有会进入同一异常状态的路径，修掉共同根因"
    private static let crashMethod = "先复现这次闪退，\(rootCause)。用回归测试验证原来的操作在修复前会触发闪退，修复后这些路径都能正常完成。"

    // A pasted old result can contain the original request between its goal and its
    // method. Recompose both paragraphs only if the middle adds no new requirement.
    private static func recast(_ input: String) -> Translation? {
        let speed = input.hasSuffix(speedMethod)
        let end = speed ? speedMethod : crashMethod
        guard input.hasSuffix(end) else { return nil }
        let seed = String(input.dropLast(end.count)).trimmed
        guard let stop = seed.firstIndex(of: "。") else { return .unavailable }
        let start = String(seed[...stop])
        let middle = String(seed[seed.index(after: stop)...]).trimmed
        if !middle.isEmpty {
            guard !middle.hasSuffix(end) else { return .unavailable }
            guard translate(middle).prompt == start + "\n\n" + end else { return .unavailable }
        }
        let actions = speed ? [
            (#"把用户卡住的那一步加速 100 倍(，.+)?。"#, "以当前最耗时的操作为目标，挑战 100 倍提速$1。"),
            (#"把(「[^」]+」)加速 100 倍(，.+)?。"#, "针对$1挑战 100 倍提速$2。")
        ] : [
            (#"让这类闪退以后都不再发生(，.+)?。"#, "从根因上消除同一类闪退$1。"),
            (#"修复(「[^」]+」)时的闪退，防止同类问题复发(，.+)?。"#, "从根因上消除$1触发的同类闪退$2。")
        ]
        guard let goal = start.rewrite(actions) else { return .unavailable }
        let method = speed
            ? "优先跳过不必要的整段计算。在同一环境用同一输入对比优化前后的总耗时，确认结果一致，再给出实际倍数。"
            : "复现故障后，追踪不同入口共有的异常条件并修复。给每个受影响的入口补上回归测试，验证修复前失败、修复后通过。"
        let ids = speed ? ["ambition","benchmark"] : ["wishPrevent","rootCause"]
        let body = goal + "\n\n" + method
        guard RewritePolicy.accepts(source: input, output: body) else { return .unavailable }
        var notes = [String: String]()
        for ref in ReferenceLibrary.get(ids) {
            notes[ref.id] = "「\(ref.id == ids.first ? goal : method)」\n\(ref.application)"
        }
        return Translation(title: speed ? "挑战性能上限" : "预防闪退", body: body, referenceIDs: ids, referenceApplications: notes)
    }

    private static func independentTasks(in source: String, commas: Bool = false) -> Translation? {
        let connector = #"(?:顺便|另外|还有一件事|还有就是|再帮我|然后|接着|同时|并且|最后|其次|再(?=写|做|帮|把|设计|开发|整理|分析|生成|回复|检查|优化|修复|列|给|准备)|以及)[：:\s]*(?:帮我|麻烦你|请)?"#
        let number = #"(?:[0-9]{1,2}(?:[、）)]|[.](?![0-9]))|第[一二三四五六七八九十]+[项点步]?[、：:])\s*"#
        let action = #"^(?:先做|先写|先把|先帮我|把|将|回复|回一下|答复|写|做|准备|整理|对比|核对|策划|规划|制作|修复|调整|修改|设计|开发|搭建|生成|创建|分析|检查|排查|优化|总结|提炼|列出|翻译|剪辑|剪短|精简|导出|润色|拟定|画|起草|处理|改写|提取|制定|编写|完成|计算|统计|输出|给我写|给我做).+"#
        var groups: [[String]] = []
        var hasAction = false
        for sentence in RewritePolicy.clauses(source, sentencesOnly: true) {
            for (index, clause) in RewritePolicy.clauses(sentence).enumerated() {
                let numbered = clause.matches("^" + number)
                let plain = clause.replacing("^" + number, "").trimmed
                let linked = plain.matches("^" + connector + ".+")
                let part = linked ? plain.replacing("^" + connector, "").trimmed : plain
                let core = RewritePolicy.stripSpeech(part)
                let starts = core.matches(action)
                let separate = numbered || (linked && (starts || plain.matches("^(?:另外|顺便|再帮我|还有一件事)"))) || (hasAction && starts && (index == 0 || commas))
                if groups.isEmpty || (separate && !core.matches(#"^(?:不要|别|不许|不能|不改|不动|不对|改口|保持|保留|只|必须|确保|禁止|限制|最多|至少|字数|总预算|预算|主题|要求|用来|目的是|说错了|我是说|而是|算了|改成这样)"#)) {
                    groups.append([part.isEmpty ? clause : part])
                    hasAction = starts
                } else {
                    groups[groups.count - 1].append(clause)
                    hasAction = hasAction || starts
                }
            }
        }
        guard groups.count > 1 else { return nil }
        var paragraphs: [String] = []
        var pending: [String] = []
        var ids: [String] = []
        var applications: [String: String] = [:]
        for (i, group) in groups.enumerated() {
            let rawTask = group.joined(separator: "，")
            let task = i == 0 ? rawTask.replacing("^先(?=帮我|设计|做|写|把|开发)", "") : rawTask
            let piece = translate(task)
            if piece.disposition != .rewritten || !piece.isValid(for: task) {
                let question = piece.disposition == .clarification ? piece.body : "希望得到什么具体结果？"
                pending.append("「\(task)」\(question)")
                continue
            }
            for paragraph in piece.body.components(separatedBy: "\n\n") where !paragraphs.contains(paragraph) {
                paragraphs.append(paragraph)
            }
            for id in piece.referenceIDs where !ids.contains(id) && ids.count < 3 {
                ids.append(id)
                applications[id] = piece.referenceApplications?[id]
            }
        }
        guard !paragraphs.isEmpty else {
            return Translation(title: "需要补充", body: "请先说明各项任务分别需要交付什么结果？", referenceIDs: [], disposition: .clarification)
        }
        let body = paragraphs.joined(separator: "\n\n")
        guard RewritePolicy.accepts(source: source, output: body) else { return .unavailable }
        return Translation(title: "整理多项任务", body: body, referenceIDs: ids, referenceApplications: applications).addingPending(pending)
    }

    private struct SpokenRule: Decodable {
        let intent: String
        let pattern: String
        let context: String?
        let principle: String?
        let goal: String
        let method: String
    }

    // Both desktop clients ship the same inventory. Never read rules from the input directory.
    private static let spokenRules: [SpokenRule] = {
        guard let url = Bundle.main.url(forResource: "SpokenRules", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([SpokenRule].self, from: data)) ?? []
    }()

    // Read the situation and desired outcome together before interpreting short verbs.
    private static func outcome(_ input: String, _ brief: Brief) -> Translation? {
        let topic = brief.task
        guard topic.matches("优化|改进|改善|提升|提高|扩大|减少|降低|降下来|降下去|降一点|变少|少一点|变好|解决|怎么办|咋办|怎么做|变多|增多|多了起来|太高|越来越多|越来越少"),
              !brief.tasks.contains(where: { $0.matches("^(?:对比|统计|只|仅|不要|不需要|不想|别|帮我写|写|起草|回复|解释|翻译|生成|把标题|修改标题|整理|分析.*(?:数据|报告)|列出|检查|排查|修复|做一|设计|总结|提取|为什么|为啥|找找原因|查明原因|先查原因|是什么原因)|「|“|[0-9]+ *[、.)]|另外|顺便|再帮我") }),
              !input.matches("只输出|只返回|不要扩写|不推断|不分析|不要分析|不用分析|只改错别字") else { return nil }
        var details = brief.tasks.filter { !$0.matches("^(?:能不能|请|帮我|能否|麻烦|想|再|可以|给我|稍微|需要)*(?:优化|改善|改进|调整|提升|改好|完善)(?:一下|下|一点|一些|它|这个)?$") }
        guard let rule = spokenRules.first(where: { rule in
            rule.pattern == "@outcome" && (rule.context.map { topic.matches($0) } ?? false)
        }) else {
            // The object can be in a different clause from the action.
            guard details.count >= 2, details.count < brief.tasks.count,
                  let index = details.firstIndex(where: { $0.matches("^(?:希望|想要|目标是|争取|最好能|需要|想)(?:能|可以|能够)?(?:让|使)?(.{2,})$|^(?:让|使)(.{2,})$") }) else { return nil }
            let desired = details.remove(at: index).replacing("^(?:希望|想要|目标是|争取|最好能|需要|想)(?:能|可以|能够)?(?:让|使)?(.{2,})$|^(?:让|使)(.{2,})$", "$1$2")
            guard let goal = brief.complete("以「\(desired)」为目标制定改进方案") else { return nil }
            let draft = Translation(title: "制定改进方案", body: goal + "\n\n根据现状找出最影响目标的因素，说明判断依据。按优先级给出具体改动，逐项说明如何对照改动前后的效果。", referenceIDs: [])
            return draft.isValid(for: input) ? draft.addingPending(details, label: "现状与要求") : nil
        }
        var goal = rule.goal
        if rule.intent == "减少店铺差评" {
            guard !topic.matches("增加差评|提高差评|让差评变多") else { return nil }
            if !topic.matches("变多|增多|多了起来|越来越多|增加|升高|上升") {
                goal = "分析店铺收到差评的原因，提出减少差评的具体措施"
            }
            details.removeAll { $0.matches("^(?:(?:我们|我的|我家|这家)?(?:店铺|店里|店|网店)的?)?(?:最近|近期)?的?差评(?:变多|增加|增多|太多|越来越多|多了起来)(?:了)?$|^(?:让|希望|想让|希望能让)?差评(?:变少|少一点|减少|降下来)(?:了)?$|^(?:如何|怎么|怎样)?(?:减少|降低)(?:店铺)?差评$") }
        }
        guard let lead = brief.complete(goal) else { return nil }
        let output = Translation(title: rule.intent, body: lead + "\n\n" + rule.method, referenceIDs: [])
        return output.isValid(for: input) ? output.addingPending(details, label: "现状与目标") : nil
    }

    // Classify each clause independently. An unrecognized detail stays with its task.
    private static func fromSpeech(_ input: String, _ brief: Brief) -> Translation? {
        guard !input.matches("只输出|只返回|不要扩写|别扩写|只改错别字|原样输出|一字不改|不要补充|不要追问|不追问|不用问|禁止提问|不要提问|直接给正文"),
              !MatchingPolicy.assess(tasks: brief.tasks, limits: brief.limits, source: input).literal else { return nil }
        var instructions: [String] = []
        var details: [String] = []
        var methods: [String] = []
        var title = ""
        let advice = spokenRules.first { $0.intent == "解决问题" }?.pattern
        for part in brief.tasks {
            let text = part.replacing("^(?:(?:你|您)?(?:能不能|能否|可不可以|可以|麻烦|请|帮我|给我|替我|帮忙|帮咱|我需要你|我希望你|我想让你|我想请你|想请你|劳烦|能帮我|帮我把|然后|顺便|再帮我|最好能|不妨) *)+", "").replacing("(?:可以吗|好不好|行吗|好吗|吗)$", "")
            let isAdvice = advice.map { text.matches($0) } ?? false
            guard !text.matches("^(?:不|别|只|禁止|无需|不要|保持|保留|避免|限制|先别|先不|暂不|最多|至少|目前|现在|因为|由于|希望|目标|想让|要求|最好|预算|时间|每天|每周|仅|必须|字数|面向|用途|对象|用来|用于|为了|注意|原样)"),
                  let rule = spokenRules.first(where: { rule in
                      (rule.pattern == "@advice" ? isAdvice : text.matches(rule.pattern)) && (rule.context.map { brief.task.matches($0) } ?? true)
                  }) else {
                details.append(part)
                continue
            }
            let goal = rule.pattern == "@advice" ? rule.goal : text.replacing(rule.pattern, rule.goal)
            if rule.intent == "解决问题", !instructions.isEmpty { continue }
            if rule.intent == "解决问题", brief.tasks.count == 1 || brief.task.matches("^(?:这个|那个|这件事|这个东西|这里)(?:我)?(?:不太满意|不满意|不太好|不行|不好用)?，") { return nil }
            if !instructions.contains(goal) { instructions.append(goal) }
            if !methods.contains(rule.method) { methods.append(rule.method) }
            title = rule.intent
        }
        guard !instructions.isEmpty, let lead = brief.complete(instructions.joined(separator: "。")) else { return nil }
        let body = lead + "\n\n" + methods.joined(separator: "\n")
        let draft = Translation(title: instructions.count == 1 ? title : "整理多项任务",
                                body: body, referenceIDs: [])
        // Only the newly written instruction counts towards the anti-echo check.
        guard draft.isValid(for: input) else { return nil }
        return draft.addingPending(details, label: "背景与要求")
    }

    // Keep explicit opt-outs, but ask for missing context when no safe rewrite is available.
    static func translate(_ input: String) -> Translation {
        let draft = draft(input)
        // Only credit a method when the final text actually uses its full advice.
        guard draft.disposition == .rewritten, draft.referenceIDs.isEmpty, draft.pending == nil,
              let link = spokenRules.first(where: { $0.principle != nil && draft.body.contains($0.method) }),
              let id = link.principle, let method = ReferenceLibrary.methods.first(where: { $0.id == id }),
              let excerpt = link.method.split(separator: "。").first else { return draft }
        return Translation(title: draft.title, body: draft.body, referenceIDs: [id],
                           referenceApplications: [id: "「\(excerpt)」\n\(method.application)"])
    }

    private static func draft(_ input: String) -> Translation {
        let result = compose(input)
        guard result.disposition == .unchanged, !RewritePolicy.shouldReturnOriginal(input),
              !input.matches("不追问|不要提问|不用问|直接给正文|只输出|勿追问") else { return result }
        let brief = Brief(input)
        if let action = brief.task.rewrite([
            ("(?:把|将)(.+?)从 *([0-9.]+ *毫秒) *降到 *([0-9.]+ *毫秒)(?:就够|即可)?", "将$1耗时由 $2 降至 $3。固定测试环境和输入，对比优化前后的耗时并核对结果一致"),
            ("(.{0,12}?)(?:要|想|准备)?(?:跟|和|向)(.{1,16}?)(?:聊聊|聊|谈谈|谈|提)(.+?)，(?:不知道|不清楚)?(?:怎么|如何|咋)(?:开口|说|表达|沟通|聊)(?:比较好|才好|合适|好)?", "为$1与$2讨论「$3」准备一段自然的开场白。说明如何提出诉求，再给出对方有顾虑时的回应示例"),
            ("(.+?)，(?:不知道|不清楚)?(?:怎么|如何|咋)(?:开口|说|表达|沟通|聊)(?:比较好|才好|合适|好)?", "针对「$1」这件事，给我一段可以直接说的开场白，再说明如何自然地提出诉求，以及对方有顾虑时可以怎么回应"),
            ("(?:想|打算|准备)?把(.+?)(?:弄成|做成|变成|改成)(.+?)，(?:送给|给)(.+)", "为$3制作$2，素材是$1。先给出内容顺序和一个示例，再列出制作步骤及需要补齐的素材"),
            ("(?:我)?(?:打算|准备|计划|想要|想)?([^，]+?)，预算(?:是|只有|大概)?(.+?)，(?:给点建议|给些建议|该怎么办|怎么做|怎么安排|怎么规划)", "为「$1」拟一份可执行的方案。预算为$2，列出主要开支、优先顺序和第一步要验证的假设，标明估算依据"),
            ("(?:想想|想一下|推荐一下|推荐|建议一下)?(.+?)(?:去哪儿|去哪|去哪里)玩(?:比较好|好)?", "推荐适合「$1」的游玩地点。先确认出发地、交通方式和可用时间，再按路程、费用和适合人群比较候选地点"),
            ("(?:我)?(?:打算|准备|计划|想要|想)([^，]{3,80})", "围绕「$1」制定行动方案，列出第一步、需要的条件和判断是否完成的方法，缺少的信息单独列明"),
            ("(?:给点建议|帮忙出主意|想想办法|支个招|出出主意|想想|想一下|出个主意)(.{3,80})", "针对「$1」提出可行的做法，分别说明适用条件、代价和可以立刻尝试的第一步"),
            ("(.+?)，(?:给点建议|给些建议|有啥建议|怎么办|怎么搞|咋办|怎么弄|有什么办法|有啥办法|该怎么做|应该怎么做)", "针对「$1」给出具体建议。先说明可能的原因及判断依据，再按优先级列出可以尝试的步骤和检查效果的方法"),
            ("(?:怎么|如何|怎样|咋)(.{3,80})", "说明实现「$1」的具体步骤，每一步写清前提、操作和预期结果，指出常见错误及排查办法")
        ]), let body = brief.complete(action) {
            let rewrite = Translation(title: "整理口述需求", body: body, referenceIDs: [])
            if rewrite.isValid(for: input) { return rewrite }
        }
        if let spoken = fromSpeech(input, brief) { return spoken }
        let question = input.matches("不太满意|不满意|优化|改进|改善|不好用|没效果|不太好") ? "你最想改善哪一点，怎样才算达到预期？"
            : input.matches("报错|出错|失败|异常|故障|不正常|有问题|坏了") ? "原本期待看到什么结果，实际发生了什么？" : "你希望我根据这段内容做什么，最后交付什么结果？"
        let answer = Translation(title: "需要补充", body: question, referenceIDs: [], disposition: .clarification)
        return answer.isValid(for: input) ? answer : result
    }

    private static func compose(_ input: String) -> Translation {
        let original = input.trimmed
        guard !original.isEmpty else { return .unavailable }
        if RewritePolicy.shouldReturnOriginal(input) { return .unchanged(input) }
        let brief = Brief(original)
        let match = MatchingPolicy.assess(tasks: brief.tasks, limits: brief.limits, source: original)
        if !match.literal, let review = brief.contextualReview(noChanges: match.noChanges), let goal = brief.complete(review.goal) {
            let excerpts = [review.evidenceID: review.evidence, "goalOutcome": review.verification]
            let ids = [review.evidenceID, "goalOutcome"]
            var applications: [String: String] = [:]
            for source in ReferenceLibrary.get(ids) {
                if let excerpt = excerpts[source.id] { applications[source.id] = "「\(excerpt)」\n\(source.application)" }
            }
            let output = Translation(title: review.repair ? "排查并修复故障" : "明确检查目标",
                                     body: goal + "\n\n" + review.evidence + review.verification,
                                     referenceIDs: ids, referenceApplications: applications)
            if output.isValid(for: original) { return output }
        }
        if !match.literal, let diagnosis = brief.task.rewrite([
            ("(?:为什么|为啥|怎么)(?:我)?(?:每次)?(.{1,45}?)(?:都|总是|一直)?(?:这么|那么|很|特别)?慢", "定位「$1」耗时过长的原因。请按操作步骤分别计时，区分已验证的瓶颈和待验证的推测，给出判断依据"),
            ("(.{1,50}?)(?:最近|运行起来|运行时|运行|用起来|用着|一直|老是|总是|特别|有点|很|太|非常|经常|又|偶尔){0,4}(?:卡顿|卡住|卡死|卡|慢|转圈|没反应|无响应)(?:了)?，(?:先|只)?(?:找找|找一下|找|查查|查一下|查|排查一下|排查|看看|分析一下|分析|定位)(?:一下)?(?:是什么|什么|下)?原因", "诊断「$1」响应迟缓的原因。先确认触发操作、环境和复现频率，再对各环节分别计时，区分已验证的瓶颈和待验证的猜测。列出每个判断的证据和下一步验证方法，先不修改代码"),
            ("(.{1,50}?)(?:最近|老是|一直|总是|经常|有点|很|太){0,4}(转圈|没反应|无响应|卡住|卡顿|卡|慢)(?:了)?，(?:咋回事|怎么回事|什么原因|为什么|怎么排查)", "排查「$1」出现「$2」的原因。按可能性列出原因和对应的验证操作，说明每一步看到什么现象可以排除哪种可能"),
            ("(?:发什么返[回还]什么|输入什么就?返回什么|发送什么就?返回什么)(?:，(?:完全|根本|都|就是)?(?:没[有做]?|不)(?:改写|变化|翻译))?", "排查改写工具的输出与输入完全相同的问题。用一条已知能改写的样例和一条自由口述对照测试，分别检查规则匹配、结果校验和界面显示，指出在哪一步退回原句及验证依据")
        ]), let body = brief.complete(diagnosis) {
            let report = Translation(title: "定位问题原因", body: body, referenceIDs: [])
            if report.isValid(for: original) { return report }
        }
        let candidate = rewrite(original, brief: brief, match: match)
        let valid = candidate.isValid(for: original)
        if (!valid || candidate.referenceIDs.isEmpty), !match.literal, let outcome = outcome(original, brief) { return outcome }
        if valid && (candidate.disposition == .clarification || !candidate.referenceIDs.isEmpty) { return candidate }
        if !match.literal, !match.direct, let frame = brief.goalOutcome(), let goal = brief.complete(frame.goal),
           let reference = ReferenceLibrary.get(["goalOutcome"]).first {
            let output = Translation(title: "明确交付结果", body: goal + "\n\n" + frame.check, referenceIDs: [reference.id],
                                     referenceApplications: [reference.id: "「\(frame.check)」\n\(reference.application)"])
            if output.isValid(for: original) { return output }
        }
        if valid { return candidate }
        if !match.literal, let split = independentTasks(in: original, commas: true),
           split.isValid(for: original) { return split }
        // Never drop a second task or reinterpret a literal transformation.
        guard !match.literal, !match.direct, brief.tasks.count == 1,
              let task = brief.tasks.first else { return .unchanged(input) }
        let fallback: Translation
        if task.matches("^(?:做|列|写|整理|生成)(?:一份|个|一个)?清单$") {
            fallback = Translation(title: "需要补充", body: "这份清单要用来核对什么？", referenceIDs: [], disposition: .clarification)
        } else if let action = task.rewrite([
            ("(?:设计|做|生成|制作)(?:一个|个|一款)?(.{0,50}(?:logo|标志|图标|海报))", "为「$1」提出视觉设计方案，说明主体、配色和构图如何体现用途，并给出可直接用于出图的描述"),
            ("(?:开发|写|搭建|创建|做|制作|设计)(?:一个|个|一款|一套)?(.{1,60}(?:软件|网页|网站|小程序|系统|工具|应用|app|脚本|插件))", "实现「$1」的最小可用版本，先说明核心使用流程，再给出实现和验证步骤"),
            ("(?:制作|做|生成|创建|写|拟定|准备|设计)(?:一个|一份|一套|个|一张|一篇|一款)?(.{2,60})", "交付「$1」，围绕实际用途组织内容，标明需要我确认的信息，并给出检查成品是否符合要求的具体标准")
        ]), let body = brief.complete(action) {
            fallback = Translation(title: "明确交付要求", body: body, referenceIDs: [])
        } else { return .unchanged(input) }
        return fallback.isValid(for: original) ? fallback : .unchanged(input)
    }

    private static func rewrite(_ original: String, brief: Brief, match: MatchingPolicy.Assessment) -> Translation {
        if let alternate = recast(original) { return alternate }
        if !match.literal, let combined = independentTasks(in: original) { return combined }
        let intents = match.intents
        let focus = brief.focus
        func has(_ pattern: String) -> Bool { focus.matches(pattern) }

        if let question = brief.clarification() {
            guard RewritePolicy.accepts(source: original, output: question) else { return .unavailable }
            return Translation(title: "需要补充", body: question, referenceIDs: [], disposition: .clarification)
        }

        func result(_ title: String, _ instruction: String = "", _ ids: [String] = [],
                    goal: String? = nil,
                    excerpts: [String: String] = [:], applications: [String: String] = [:]) -> Translation {
            guard let lead = brief.complete(goal ?? brief.compose()) else { return .unavailable }
            let body = [lead, instruction].filter { !$0.isEmpty }.joined(separator: "\n\n")
            guard RewritePolicy.accepts(source: original, output: body) else { return .unavailable }
            var explanations = applications
            for reference in ReferenceLibrary.get(ids) where explanations[reference.id] == nil {
                let excerpt = excerpts[reference.id] ?? instruction
                if !excerpt.isEmpty {
                    explanations[reference.id] = "「\(excerpt)」\n\(reference.application)"
                }
            }
            return Translation(title: title, body: body, referenceIDs: ids,
                               referenceApplications: explanations.isEmpty ? nil : explanations)
        }

        if intents.contains(.mediaTrimming), let cut = brief.mediaCut() {
            if match.advisory {
                return result("先列出剪辑建议", goal: "只提出剪辑方案，说明如何做到：\(cut.goal)")
            }
            if !cut.open || match.direct || match.literal {
                return result("按要求剪辑", goal: cut.goal)
            }
            let method = "保留核心内容和必要的衔接，优先剪去无关、重复或过长的停顿。需要卡到具体时长时，先确认目标。"
            return result("精简素材时长", method, ["subtract"], goal: cut.goal)
        }
        if brief.tasks.isEmpty || match.literal {
            return result("明确要求")
        }
        if intents.contains(.reply), let reply = brief.reply() {
            if match.direct || reply.hasPurpose { return result("拟好沟通回复", goal: reply.draft) }
            let alignment = "先用你自己的话说说，你觉得我想让对方知道什么、看完后做什么"
            let recipient = reply.recipient.map { "给\($0)" } ?? ""
            let context = "如果还没看到\(reply.subject)，请先让我贴上原文"
            let goal = (["动笔前，\(alignment)", context, "等我确认后，再\(recipient)写\(reply.form)"] + reply.details).joined(separator: "。")
            return result("先确认回复目的", "", ["restate"], goal: goal, excerpts: ["restate": alignment])
        }
        let interview = "先问我问题，一次问一个"
        if intents.contains(.briefing), let briefing = brief.presentation() {
            if match.direct || (briefing.audience && briefing.outcome) {
                return result("组织汇报内容", goal: briefing.draft)
            }
            var questions: [String] = []
            if !briefing.audience { questions.append("内容讲给谁听") }
            if !briefing.outcome { questions.append("希望他们听完后做什么") }
            let outline = briefing.name.matches("PPT|幻灯片|演示文稿|演示稿") ? "逐页大纲" : "大纲"
            let goal = ([interview, "问清楚\(questions.joined(separator: "、"))，再列出\(briefing.name)的\(outline)"] + briefing.known).joined(separator: "。")
            return result("先访谈，再列大纲", "", ["interview"], goal: goal, excerpts: ["interview": interview])
        }
        if intents.contains(.planning), let plan = brief.planning() {
            if match.direct || plan.questions.isEmpty { return result("拟定行动方案", goal: plan.draft) }
            let goal = ([interview, "弄清\(plan.questions.joined(separator: "、"))，再给出\(plan.name)的分阶段行动方案"] + plan.known).joined(separator: "。")
            return result("先访谈，再定方案", "", ["interview"], goal: goal, excerpts: ["interview": interview])
        }

        let review = match.advisory || match.noChanges
        let simplify = match.simplify

        if intents.contains(.mediaPacing), !review {
            return result("调整节奏", "按实际速度完整播放一遍，检查过渡是否自然、关键信息是否来得及看清或听清。", ["prove"])
        }
        if match.direct, !intents.contains(.fault), !intents.contains(.performance), brief.compose() != nil {
            return result("明确要求")
        }

        if intents.contains(.writing), !intents.contains(.fault) || brief.task.matches("润色|改写|重写") {
            if review {
                return result("梳理表达思路", "从读者的角度看，哪句话最容易让人误解？结合原文或具体场景，说明怎样表达更准确。", ["sharpen"])
            }
            if simplify {
                return result("精简文字", "先保住读者必须知道的信息和下一步要做的事。删去铺垫、重复和空话，保留原意、数字和语气。", ["subtract"])
            }
            return result("打磨表达", "让读者第一眼就明白重点。用具体的动作和细节代替空泛的形容词，事实和数字以给定材料为准。", ["raw"])
        }

        if intents.contains(.fault) {
            let crash = has("闪退|崩溃|崩了|异常退出|突然退出|自动退出|crash")
            let fix = !review && has("修复|修好|修一下|(?:只|仅)修|解决|处理掉|优化|消除|改好|改掉|避免|别再|不再|不要.{0,4}(发生|出现|闪退|崩溃|报错)|fix")
            let limitedRepair = has("最小(?:改动|修复|范围)|(?:只|仅).{0,4}(?:修|处理|针对)|别大改|不要大改|(?:不要|别|不用).{0,4}(?:扩大|重构|测试|多余路径|其他路径)")
            let title = fix ? (crash ? "修复闪退" : "修复故障") : (crash ? "排查闪退原因" : "定位故障原因")
            let diagnose = "找出能稳定复现问题的最短操作路径，对照日志和调用栈定位原因。无法复现时，说明还缺哪些线索。"
            let logsOnly = has("(?:只|仅).{0,15}(?:看|查看|读|分析).{0,20}日志|不要复现|别复现")
            let prevent = crash && !review && !limitedRepair && !logsOnly
            guard let action = brief.fault(prevent: prevent, fix: fix, logsOnly: logsOnly) else { return .unavailable }
            if prevent {
                return result("让闪退不再复发", crashMethod, ["wishPrevent", "rootCause"], goal: action,
                              excerpts: ["wishPrevent": action, "rootCause": rootCause])
            }
            if !fix || logsOnly {
                let evidence = "区分已确认的事实和待验证的猜测"
                if logsOnly {
                    return result(title, "指出支持判断的日志行，\(evidence)。", ["sharpen"], goal: action)
                }
                let boundary = match.noChanges ? "" : "，暂不改动代码"
                return result(title, diagnose + "\n先给出排查结论，\(evidence)\(boundary)。",
                              ["repro", "sharpen"], goal: action,
                              excerpts: ["repro": diagnose, "sharpen": evidence])
            }
            if limitedRepair {
                return result(title, "沿调用链找到最早出现异常的位置，只改动引发故障的部分。", ["rootCause"], goal: action)
            }
            let verify = "针对根因做最小修复，用同一路径验证修复前会失败、修复后能通过，再检查相邻的正常流程。"
            return result(title, diagnose + "\n" + verify, ["repro", "prove"], goal: action,
                          excerpts: ["repro": diagnose, "prove": verify])
        }

        if intents.contains(.performance) {
            if match.measurementOnly, let goal = brief.baselineMeasurement() {
                let sample = "用同一输入和环境重复测量，给出测量条件、中位数和波动范围。"
                return result("测量当前性能", sample, ["benchmark"], goal: goal)
            }
            let limit = has("(?:只要|只需|只想|就想).{0,6}(?:快一点|加快一点|加速一点)|稍微(?:加快|优化|提速|快|改善|调)|小幅|微调|一点就(?:好|行|够)|别大改|不要大改|(?:不要|不用|别|无需|不必|不需要|不求|不追求|不超过).{0,8}(?:夸张|重构|极限|倍|激进)")
            guard let plan = brief.performance(review: review, modest: limit) else { return .unavailable }
            if review {
                let measure = "说明如何测量完整流程的耗时，怎样判断瓶颈在哪里。"
                let evidence = "标出还需要实测的判断"
                return result("评估提速空间", measure + "按预期收益和改动风险给方案排序，\(evidence)。",
                              ["benchmark", "sharpen"], goal: plan.goal,
                              excerpts: ["benchmark": measure, "sharpen": evidence])
            }
            let benchmark = "把提速落到用户完成操作的实际耗时，比较改动前后，并汇报实测结果。"
            if !limit && (!plan.measured || has(#"[百千万十]\s*倍|[0-9]{2,}\s*[x×倍]"#)) {
                let ambition = plan.measured ? "「\(skipWork)」\n沿用指定的挑战目标，寻找可以整段省掉的工作。"
                    : "「\(plan.goal)」\n把模糊的提速愿望改成 100 倍的挑战目标，促使 AI 寻找可以整段省掉的工作。"
                return result("挑战性能上限", speedMethod, ["ambition", "benchmark"], goal: plan.goal,
                              applications: ["ambition": ambition, "benchmark": "「\(speedCheck)」\n\(benchmark)"])
            }
            let measure = "改完用相同输入和环境复测"
            let verify = "先测用户在这一步实际要等多久，找到主要瓶颈。\(measure)，核对输出并报告实际耗时。"
            return result("优化实际耗时", verify, ["benchmark"], goal: plan.goal, applications: ["benchmark": "「\(measure)」\n\(benchmark)"])
        }

        if intents.contains(.interface) {
            let subjective = has("高级|好看|太丑|难看|美观|舒服|顺手|拥挤|自然|质感|更清楚|更清晰|更直观|更流畅|改进|优化|改善|调整一下")
            if !simplify && !subjective { return result("明确要求") }
            let focus = brief.task.matches("一眼(?:就能)?(?:先)?看到|(?:让|使)(?:人|用户|读者|访客)先看")
                ? "用字号、位置或对比度突出重点。"
                : "先明确用户第一眼该看到什么、下一步该做什么。"
            let action = simplify ? "找出抢占注意力的次要信息，用合并、隐藏或删除减少干扰，保留关键操作。" : "从字号层级、留白、对比度和操作反馈里，挑最影响使用体验的地方入手。"
            let designReview = review || brief.limits.contains { $0.matches(#"^(?:先别|暂不|先不|不要|别|不许|禁止|不)(?:修改|改动|改|动)(?:任何|整个|整套|现有|当前|这个|这套)?(?:代码|源码|界面|页面|排版|布局|设计|UI)$"#) }
            let check = designReview ? "结合具体位置说明理由，先给出设计建议。" : "在实际尺寸下检查阅读顺序和操作是否顺手。"
            return result(designReview ? "梳理设计思路" : (simplify ? "精简界面" : "优化视觉层级"),
                          focus + action + check, simplify ? ["reframe", "subtract"] : ["reframe"],
                          excerpts: ["reframe": simplify ? focus : action, "subtract": action])
        }
        if intents.contains(.evidence) {
            let evidence = "从原始材料出发，让每个关键判断都能追溯到具体证据。"
            let uncertainty = "把事实和推测分开，证据不足的地方明确标出。"
            return result("提炼关键结论", evidence + uncertainty, ["raw", "sharpen"],
                          excerpts: ["raw": evidence, "sharpen": uncertainty])
        }
        return result("明确要求")
    }
}
