import Foundation

@main enum Checks {
    static func main() throws {
        let setup = AgentConfiguration.setupPrompt!
        let readme = try String(contentsOf:Bundle.main.url(forResource:"README",withExtension:"md")!,encoding:.utf8)
        precondition(readme.contains(setup) && setup.contains("PixelPotato/agent.json") && setup.contains("standard"))
        let testDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:testDir,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:testDir)}
        let file = testDir.appendingPathComponent("agent.json")
        let defaults = UserDefaults(suiteName:UUID().uuidString)!
        func resolve(_ paths:[String] = []) -> AgentConfiguration? {
            AgentConfiguration.installed(file:file,defaults:defaults,candidates:paths)
        }
        precondition(resolve() == nil)
        let template = setup.split(separator:"\n").first { $0.hasPrefix("{") }!
        let example = try JSONDecoder().decode(AgentConfiguration.self,from:Data(template.utf8))
        precondition(example.kind == .codex && example.arguments.isEmpty)
        let fake = AgentConfiguration(kind:.standard,path:"/usr/bin/false",arguments:[])
        try JSONEncoder().encode(fake).write(to:file)
        precondition(resolve() == fake)
        try Data("{}".utf8).write(to:file)
        precondition(resolve([fake.path]) == nil)
        print("Setup prompt, missing CLI, live profile detection and invalid profile passed.")
        let methods = Set(ReferenceLibrary.methods.map(\.id))
        precondition(methods.count == 33 && methods.isSuperset(of: ReferenceLibrary.ids))
        for item in ReferenceLibrary.methods {
            precondition(ReferenceLibrary.guidance.contains("\n" + item.id + "｜"))
            precondition(URL(string: item.address)?.scheme == "https" && !item.quote.isEmpty)
        }
        precondition(ReferenceLibrary.guidance.contains("不要先重复"))
        let request = "不要改写，只帮我标出有歧义的句子"
        precondition(!RewritePolicy.isGreeting(request) && RewritePolicy.isGreeting("早上好！"))
        precondition(!RewritePolicy.isGreeting("你好，帮我写封邮件。"))
        let packet = #"""
        {"disposition":"rewritten","body":"不要改写，只帮我标出有歧义的句子，并列出每种可能的理解。","references":[null,{"id":"bad"},{"id":"raw","excerpt":"不存在","application":"无关"},{"id":"contrast","excerpt":"每种可能的理解","application":"对照不同读法"},{"id":"contrast","excerpt":"理解","application":"重复"}]}
        """#
        let answer = try CodexTranslator.decode(Data(packet.utf8), for: request)
        precondition(answer.isValid(for: request) && answer.referenceIDs == ["contrast"])
        precondition(answer.prompt == request + "，并列出每种可能的理解。")
        let plain = try CodexTranslator.decode(Data(answer.prompt.utf8), for: request, plain: true)
        precondition(plain.prompt == answer.prompt && plain.referenceIDs.isEmpty && plain.isValid(for: request))
        let unchanged = try CodexTranslator.decode(Data(request.utf8), for: request, plain: true)
        precondition(unchanged.disposition == .unchanged)
        let question = try CodexTranslator.decode(Data(#"{"disposition":"clarification","body":"需要交付哪种文件"}"#.utf8), for: request)
        precondition(question.disposition == .clarification && question.isValid(for: request))
        for invalid in ["", "{}", "error: failed", "{bad", #"{"disposition":"rewritten","body":""}"#] {
            precondition((try? CodexTranslator.decode(Data(invalid.utf8), for: request, plain: true)) == nil)
        }
        precondition(OfflineTranslator.translate("每回切换账号就崩溃，彻底解决").body.contains("「切换账号」"))
        precondition(OfflineTranslator.translate("最近的差评多了起来").referenceIDs == ["raw"])
        print("Method index, online copy, citations and local actions passed.")
        let casesURL = Bundle.main.url(forResource: "SpokenCases", withExtension: "json")!
        let cases = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: casesURL))
        for row in cases {
            let response = OfflineTranslator.translate(row[0])
            precondition(response.disposition == .rewritten && response.isValid(for: row[0])
                && row.dropFirst().allSatisfy { response.body.contains($0) }, row[0] + " → " + response.body)
        }
        print("Spoken requests passed: \(cases.count)")
        precondition(OfflineTranslator.translate("做一份清单").disposition == .clarification)
        for request in ["帮我设计一个logo", "我想做一个记账软件", "帮我做一个旅行攻略"] {
            let result = OfflineTranslator.translate(request)
            precondition(result.disposition == .rewritten && result.isValid(for: request), request)
        }
        let multi: [(String, [String])] = [
            ("这个程序有点卡，帮我找找原因", ["这个程序", "原因", "证据"]),
            ("我这电脑最近老是转圈，咋回事啊", ["电脑", "转圈", "验证"]),
            ("明天要跟老板聊涨工资，怎么开口比较好", ["老板", "涨工资", "开场白"]),
            ("想把家里的旧照片弄成一本纪念册，送给爸妈", ["旧照片", "纪念册", "爸妈"]),
            ("发什么返回什么，完全没有改写", ["输出", "输入", "检查"]),
            ("我准备开一家咖啡店，预算5万，给点建议", ["咖啡店", "5万", "开支"]),
            ("帮我想想周末带孩子去哪儿玩", ["周末", "孩子", "出发地"]),
            ("帮我设计一个logo，别用红色。帮我做一个记账软件", ["logo", "不得用红色", "记账软件"]),
            ("1. 帮我做个汇报 PPT\n2. 做一份清单\n3. 把保存按钮改成蓝色", ["PPT", "保存按钮", "蓝色", "待确认", "清单要用来核对什么"]),
            ("帮我回复这条私信，另外火星排班流程还得弄一弄", ["私信", "待确认", "火星排班流程还得弄一弄"]),
            ("帮我设计一个logo，做一个记账软件", ["视觉设计", "记账软件"]),
            ("帮我写一篇小红书文案，然后做一个记账软件", ["小红书", "记账软件"]),
            ("把标题改为「做一份清单，另外写邮件」，再把按钮改成绿色", ["「做一份清单，另外写邮件」", "绿色"]),
            ("先帮我设计一个logo，再帮我做一个记账软件", ["视觉设计", "记账软件"])
        ]
        for (request, phrases) in multi {
            let result = OfflineTranslator.translate(request)
            precondition(result.disposition == .rewritten && result.isValid(for: request), request)
            precondition(phrases.allSatisfy { result.body.contains($0) }, result.body)
        }
        for text in ["未解析的自由口述xyz", "这个东西我不太满意，你帮我想想办法"] {
            let response = OfflineTranslator.translate(text)
            precondition(response.disposition == .clarification && response.isValid(for: text), text)
        }
        precondition(!OfflineTranslator.translate("这个程序有点卡，帮我找找原因").body.contains("100 倍"))
        let report = "bug 修复\n请检查一下第一版的翻译器，有用户反馈发什么返回什么，检查下是什么问题？"
        let bug = OfflineTranslator.translate(report)
        precondition(bug.disposition == .rewritten && bug.isValid(for: report))
        for word in ["第一版的翻译器", "输出都与原文相同", "复现", "修复根因", "回归测试"] {
            precondition(bug.body.contains(word))
        }
        let ids = Set(ReferenceLibrary.ids)
        precondition(ids.count == ReferenceLibrary.all.count)
        for source in ReferenceLibrary.all {
            precondition(URL(string:source.address)?.scheme == "https" && !source.quote.isEmpty)
        }
        func assessed(_ task: String) -> MatchingPolicy.Assessment {
            MatchingPolicy.assess(tasks: RewritePolicy.clauses(task), limits: [], source: task)
        }
        let quotation = assessed("把产品方案里的标题改为「程序闪退了」")
        precondition(!quotation.intents.contains(.fault))
        let subjectMatter = assessed("根据这个产品报错写一条公告")
        precondition(!subjectMatter.intents.contains(.fault))
        let media = assessed("把这段口播视频加速到1.5倍，字幕不动")
        precondition(media.intents.contains(.mediaPacing) && !media.intents.contains(.performance))
        let trimming = assessed("帮我把这条视频剪短点")
        precondition(trimming.intents.contains(.mediaTrimming) && !trimming.intents.contains(.mediaPacing))
        precondition(!assessed("压缩这条视频的文件体积").intents.contains(.mediaTrimming))
        let startup = assessed("准备降低网页的启动耗时")
        precondition(startup.intents.contains(.performance) && !startup.advisory)
        let measure = assessed("现在网页卡顿了，先测试耗时")
        precondition(measure.intents.contains(.performance) && measure.advisory)
        precondition(assessed("我该怎么回这条微信消息").intents.contains(.reply))
        precondition(assessed("准备一个周会复盘汇报").intents.contains(.briefing))
        precondition(assessed("下个月想办一场用户体验活动，帮我规划一下").intents.contains(.planning))

        var count = 0
        @discardableResult
        func check(_ input: String, _ expected: [String], _ keep: [String] = []) -> Translation {
            let result = OfflineTranslator.translate(input)
            count += 1
            precondition(!result.prompt.isEmpty && result.prompt == result.body, input)
            precondition(RewritePolicy.accepts(source: input, output: result.prompt), input)
            let raw = input.filter { $0.isLetter || $0.isNumber }
            precondition(!result.prompt.filter { $0.isLetter || $0.isNumber }.contains(raw), input)
            precondition(result.referenceIDs == expected, "\(input) → \(result.referenceIDs)")
            precondition(ids.isSuperset(of:result.referenceIDs))
            precondition(!result.prompt.contains("https://") && !result.prompt.contains("参考 ···"))
            for id in result.referenceIDs {
                guard let citation = result.referenceApplications?[id],
                      let separator = citation.range(of: "」\n"), citation.hasPrefix("「") else {
                    preconditionFailure("Missing application for \(id): \(input)")
                }
                precondition(result.prompt.contains(citation[citation.index(after: citation.startIndex)..<separator.lowerBound]))
            }
            for phrase in keep { precondition(result.prompt.contains(phrase), result.prompt) }
            return result
        }
        let speed = check("现在这个程序有点卡，我想让它运行速度更快一点",["ambition","benchmark"])
        precondition(speed.prompt.components(separatedBy: "。")[0].replacingOccurrences(of: " ", with: "").contains("100倍"))
        check("这个程序有点卡",["ambition","benchmark"],["100 倍"])
        let lag = check("运行太卡了，提高一下运行速度。",["ambition","benchmark"],["100 倍"])
        precondition(!lag.prompt.contains("运行太卡了"))
        let speedVariants = [
            "嗯，运行太卡了，提高一下运行速度吧。",
            "这个软件运行起来实在太卡了，帮我把速度提上去。",
            "这个程序运行太卡了，帮我优化一下",
            "运行太卡了，提高一下运行速度。运行太卡了，提高一下运行速度。",
            "运行太卡了，麻烦你把这个程序运行的速度提一提呗"
        ]
        for speech in speedVariants {
            let rewritten = check(speech,["ambition","benchmark"])
            precondition(rewritten.prompt == lag.prompt,speech)
            precondition(rewritten.prompt.components(separatedBy:"\n\n").count == 2)
        }
        let legacy = lag.prompt.replacingOccurrences(of:"\n\n",with:"\n运行太卡了，提高一下运行速度。\n")
        let repaired = check(legacy,["ambition","benchmark"],["100 倍","总耗时"])
        precondition(!repaired.prompt.contains("运行太卡了"))
        let detailed = check("导出 WAV 时运行太卡了，麻烦提高一下运行速度吧，不能改 API。",["ambition","benchmark"],["导出 WAV","保持 API 不变"])
        precondition(!detailed.prompt.contains("提高一下运行速度"))
        let protected = check("运行太卡了，提高一下运行速度。不能改 API。",["ambition","benchmark"],["保持 API 不变"])
        precondition(!protected.prompt.contains("运行太卡了"))
        let limited = check("程序运行太慢了，只想快一点就好，别大改。",["benchmark"],["小幅调整","改动控制在最小范围"])
        precondition(!limited.prompt.contains("100 倍"))
        check("帮我把这个程序的运行速度加快一点。",["ambition","benchmark"])
        check("帮我把程序加快100倍",["ambition","benchmark"],["100倍"])
        let bounded = check("把程序启动时间缩短到 200 毫秒",["benchmark"],["200 毫秒"])
        precondition(!bounded.prompt.replacingOccurrences(of: " ", with: "").contains("100倍"))
        check("先讨论程序可以提速多少，不改代码",["benchmark","sharpen"],["先评估","保持代码不变"])
        let timed = check("导出 WAV 从 40 秒降到 8 秒，别降采样率。",["benchmark"],["导出 WAV","40 秒","8 秒","采样率不得降低"])
        precondition(!timed.prompt.contains("100 倍"))
        let corrected = check("提速 100 倍，不对，2 倍就够，API 不动。",["benchmark"],["2 倍","保持 API 不变"])
        precondition(!corrected.prompt.contains("100"))
        check("只评估一下性能",["benchmark","sharpen"],["评估","提速空间"])
        let crash = check("检查这个闪退",["wishPrevent","rootCause"],["让这类闪退以后都不再发生","回归测试"])
        precondition(crash.prompt.hasPrefix("让这类闪退以后都不再发生"))
        check("检查一下这个闪退问题并优化",["wishPrevent","rootCause"])
        for speech in ["这个软件又闪退了，帮我优化一下问题。","检查一下这个闪退，不要发生这个闪退，就是检查一下这个闪退问题并优化"] {
            let fixed = check(speech,["wishPrevent","rootCause"],["回归测试"])
            precondition(!fixed.prompt.contains(speech))
        }
        check("导出 WAV 时闪退，帮我修复",["wishPrevent","rootCause"],["导出 WAV"])
        let scoped = check("导出 WAV 时又闪退了，麻烦帮我修复一下吧。",["wishPrevent","rootCause"],["导出 WAV"])
        precondition(!scoped.prompt.contains("麻烦帮我"))
        check(lag.prompt,lag.referenceIDs,["100 倍","总耗时"])
        check(detailed.prompt,detailed.referenceIDs,["100 倍","导出 WAV","保持 API 不变"])
        check(protected.prompt,protected.referenceIDs,["100 倍","保持 API 不变"])
        check(crash.prompt,crash.referenceIDs,["闪退","回归测试"])
        check(scoped.prompt,scoped.referenceIDs,["导出 WAV","闪退","回归测试"])
        precondition(check("检查一下这个闪退，别让它再发生了",crash.referenceIDs).prompt == crash.prompt)
        check("只检查一下这个闪退问题",["repro","sharpen"],["暂不改动代码"])
        let logs = check("只看日志，程序闪退了",["sharpen"],["日志行"])
        precondition(!logs.prompt.contains("复现"))
        let logReview = check("只看支付页闪退日志，不要复现，也不要改代码。",["sharpen"],["支付页","闪退日志","不执行复现","保持代码不变"])
        precondition(!logReview.prompt.contains("回归测试"))
        check("保存时闪退，先复现再最小修复，别重构。",["rootCause"],["保存","先复现","最小改动","禁止重构"])
        let directInput = "把保存按钮改成蓝色，其他地方先别动。"
        let direct = check(directInput,[],["将保存按钮的颜色设为蓝色","保持其他地方不变"])
        precondition(direct.disposition == .rewritten)
        check("把保存按钮改成蓝色",[],["将保存按钮的颜色设为蓝色。"])
        check("嗯，麻烦帮我把保存按钮改成蓝色吧。",[],["将保存按钮的颜色设为蓝色。"])
        check("提醒小李明天带伞",[],["小李","明天","带伞"])
        check("把登录界面做得更高级，不能改按钮颜色",["reframe"],["登录界面","保持按钮颜色不变"])
        check("登录页高级一点，品牌红 #D33、字号和文案都别动。",["reframe"],["登录页","品牌红 #D33、字号和文案不变"])
        let designInput = "这个页面的字也太多了，我就想让人一眼看到价格，购买按钮先别动。"
        let design = check(designInput,["reframe","subtract"],["精简这个页面的文字","第一眼看到价格","保持购买按钮不变"])
        precondition(design.disposition == .rewritten)
        check("这页的字太多了，让用户先看价格，购买按钮先别动。",["reframe","subtract"],["第一眼看到价格","保持购买按钮不变"])
        let video = check("导出视频的时候老是闪退，你先看看是哪儿出了问题，别动代码。",["repro","sharpen"],["导出视频","保持代码不变"])
        precondition(video.disposition == .rewritten && !video.prompt.contains("老是闪退"))
        let unclear = OfflineTranslator.translate("嗯，那个文件你帮我弄一下，我等会儿要发给客户。")
        precondition(unclear.disposition == .clarification && unclear.prompt == "你需要我怎么处理文件？" && unclear.referenceIDs.isEmpty)
        check("精简口播文案，保留 30 秒的限制",["subtract"],["口播文案","30 秒","上限"])
        check("整理资料，对比两种工具",["raw","sharpen"],["资料","两种工具","差异"])
        check("只整理口述，不要补充",[],["口述","不得添加新内容"])
        check("帮我写一篇关于人工智能的文章",["raw"],["以人工智能为主题","一篇文章"])
        check("帮我写一篇小红书文案，字数不要超过200字。",["raw"],["小红书","200字","上限"])
        let reply = check("帮我回一下这封邮件",["restate"],["对方","知道","确认"])
        precondition(reply.disposition == .rewritten && reply.prompt.contains("自己的话"))
        check("回下这封邮件",["restate"],["确认"])
        check("回一下客户的邮件，告诉对方周五交付",[],["客户","周五交付"])
        let deck = check("帮我做个汇报 PPT",["interview"],["PPT","一次","问题","大纲"])
        precondition(deck.disposition == .rewritten)
        check("准备一份项目汇报PPT",["interview"],["项目","大纲"])
        check("给老板做一份项目汇报 PPT，争取批准预算",[],["老板","项目汇报 PPT","预算"])
        check("我该怎么回这条微信消息",["restate"],["微信","确认"])
        let directMessage = check("回复这条私信，告诉对方周三可以补发，直接给正文",[],["私信","周三","补发"])
        precondition(!directMessage.prompt.contains("等我确认"))
        check("用英文回复客户，说周五交付，只输出正文",[],["英文","客户","周五交付","正文"])
        let meeting = check("准备一下周会汇报",["interview"],["周会汇报","一次","大纲"])
        precondition(!meeting.prompt.contains("PPT"))
        check("做一份融资路演的演示文稿",["interview"],["融资路演","大纲"])
        check("帮我写个内部培训计划",["interview"],["培训","一次"])
        check("给客户策划一个下周线上发布会，预算两千元，不要安排线下活动",["interview"],["客户","下周线上发布会","两千元","不得安排线下活动"])
        let specified = check("为新员工做一份培训PPT，目的是让他们通过上手测验，只输出大纲",[],["新员工","测验","大纲"])
        precondition(!specified.prompt.contains("先问我"))
        check("我想做汇报 PPT，先直接给大纲，不追问",[],["汇报 PPT","大纲","不得追问"])
        check("把产品方案里的标题改为「程序闪退了」，保留其余内容",[],["「程序闪退了」","其余内容"])
        check("把标题换成「测试期」，顺便把按钮改为绿色",[],["「测试期」","按钮","绿色"])
        check("回复这条私信，另外把保存按钮改成绿色",["restate"],["私信","确认","保存按钮","绿色"])
        check("写一段小红书文案，主题是「程序闪退与卡顿」",["raw"],["小红书","「程序闪退与卡顿」"])
        check("把这段口播视频加速到1.5倍，字幕不动",["prove"],["1.5","字幕"])
        let trim = check("帮我把这条视频剪短点",["subtract"],["缩短这条视频的时长","保留核心内容"])
        precondition(!trim.prompt.contains("播放速度") && !trim.prompt.contains("100 倍"))
        check("精剪这段采访",["subtract"],["这段采访","保留核心内容"])
        check("把这段音频时长压缩到一分钟",[],["这段音频","一分钟"])
        check("把这段口播剪到30秒，字幕不动",[],["口播","30秒","保持字幕不变"])
        check("这条视频的开头剪掉五秒",[],["这条视频的开头","五秒"])
        check("这条视频太长了，剪到30秒",[],["这条视频","30秒"])
        check("把视频导出时间缩短到 20 秒",["benchmark"],["视频导出耗时","20 秒"])
        check("让网页首屏加载快些",["ambition","benchmark"],["首屏","加载"])
        let baseline = check("先测一下网页首屏耗时，别改代码",["benchmark"],["首屏","耗时","保持代码不变"])
        precondition(!baseline.prompt.contains("方案") && !baseline.prompt.contains("提速"))
        check("现在网页卡顿了，先测试耗时",["benchmark"],["网页耗时"])
        check("导入 CSV 后应用突然退出，能不能先看看原因，不要修复",["repro","sharpen"],["导入 CSV","原因"])
        let lastTarget = check("程序启动太慢，先试快10倍，不对，5倍就够，接口不动",["benchmark"],["启动","5倍","接口"])
        precondition(!lastTarget.prompt.contains("10倍"))
        check("核对报告里的数字来源",["raw","sharpen"],["报告","来源"])
        check("写一条 20 字以内的店铺通知，原样保留「今天不营业」。",["raw"],["20 字以内","店铺通知","「今天不营业」须逐字保留"])
        check("把「明早九点见，别迟到！」翻成英文，只给译文。",[],["「明早九点见，别迟到！」","英文","仅包含译文"])
        check("把这个动画加快一点",["prove"],["加快","动画的节奏"])
        check("对比 3 月和 4 月退款率，排除取消订单，不推断原因。",["raw","sharpen"],["3 月和 4 月退款率","剔除取消订单","不得推断原因"])
        check("四个人去成都三天，总预算 3000 元，不含往返交通。",[],["四个人","成都","三天","总花费不超过 3000 元","往返交通不计入预算"])
        check("只讨论要不要搬办公室，先别做决定。",[],["搬办公室的利弊","暂缓决策"])
        check("旧方案别删，复制一份，把它改名为 V2。",[],["副本命名为 V2","保留旧方案"])

        // Exercise the same rejection path used for model responses and local fallback.
        for echo in [
            "帮我把保存按钮改成蓝色", "请把保存按钮改成蓝色。", "把保存按钮 改成 蓝色！",
            "目标：把保存按钮改成蓝色。\n\n在不同屏幕上测试。",
            "确认对比度。\n\n原句：帮我把保存按钮改成蓝色。\n给出预览。",
            "更换保存按钮的颜色。\n更换保存按钮的颜色！"
        ] {
            precondition(!RewritePolicy.accepts(source:"嗯，帮我把保存按钮改成蓝色吧。",output:echo), echo)
        }
        precondition(!RewritePolicy.accepts(source: "运行太卡了，提高一下运行速度。",output:legacy))
        precondition(!RewritePolicy.accepts(source: "帮我运行一下",output:"请运行。给出检查结果。"))
        precondition(!RewritePolicy.accepts(source: "检查闪退，不能改 API",output:"检查闪退。保持 API 不变。"))
        precondition(RewritePolicy.accepts(source: "检查闪退，不能改 API",output:"定位触发闪退的操作，不能改 API。"))
        check("为下周活动准备一份核对清单",["goalOutcome"],["下周活动","核对清单","怎样算完成"])
        check("把访谈反馈整理成一张对照表",["goalOutcome"],["访谈反馈","对照表","一条原始信息"])
        check("这次要确认展台电源够不够，最后给我一句明确结论，别改设备",["goalOutcome"],["展台电源","用一句话给出明确结论","保持设备不变"])
        for input in ["早上好", "早上好！🌞", "🙂", "  早上好\n\n   ", "原样返回：早上好"] {
            let result = OfflineTranslator.translate(input)
            precondition(result.disposition == .unchanged && result.prompt == input, input)
            precondition(result.referenceIDs.isEmpty && result.isValid(for: input), input)
        }
        precondition(!Translation.unchanged("别的句子").isValid(for: "早上好"))
        precondition(OfflineTranslator.translate("  ").prompt.isEmpty)
        print("Translation checks passed (\(count) rewrites and policy checks)")
    }
}
