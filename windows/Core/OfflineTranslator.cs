using static PromptMythmaker.Core.MatchingPolicy;

namespace PromptMythmaker.Core;

public static class OfflineTranslator
{
    private const string SpeedCheck = "用相同输入和环境实测改动前后的完整耗时";
    private const string SkipWork = "找出哪些工作能整段省掉。";
    private const string SpeedMethod = SkipWork + SpeedCheck + "，核对输出正确，报告实际提速倍数。";
    private const string RootCause = "找出所有会进入同一异常状态的路径，修掉共同根因";
    private const string CrashMethod = "先复现这次闪退，" + RootCause + "。用回归测试验证原来的操作在修复前会触发闪退，修复后这些路径都能正常完成。";

    private sealed record SpokenRule(string Intent, string Pattern, string Goal, string Method, string? Context, string? Principle);
    private static readonly Lazy<SpokenRule[]> SpokenRules = new(() =>
    {
        using var stream = typeof(OfflineTranslator).Assembly.GetManifestResourceStream("SpokenRules.json");
        return stream is null ? [] : System.Text.Json.JsonSerializer.Deserialize<SpokenRule[]>(stream,
            new System.Text.Json.JsonSerializerOptions { PropertyNameCaseInsensitive = true }) ?? [];
    });

    private static Translation? Outcome(string input, Brief brief)
    {
        var topic = brief.Task;
        if (!topic.Matches("优化|改进|改善|提升|提高|扩大|减少|降低|降下来|降下去|降一点|变少|少一点|变好|解决|怎么办|咋办|怎么做|变多|增多|多了起来|太高|越来越多|越来越少") || brief.Tasks.Any(part => part.Matches("^(?:对比|统计|只|仅|不要|不需要|不想|别|帮我写|写|起草|回复|解释|翻译|生成|把标题|修改标题|整理|分析.*(?:数据|报告)|列出|检查|排查|修复|做一|设计|总结|提取|为什么|为啥|找找原因|查明原因|先查原因|是什么原因)|「|“|[0-9]+ *[、.)]|另外|顺便|再帮我")) ||
            input.Matches("只输出|只返回|不要扩写|不推断|不分析|不要分析|不用分析|只改错别字")) return null;
        var rule = SpokenRules.Value.FirstOrDefault(r => r.Pattern == "@outcome" && r.Context != null && topic.Matches(r.Context));
        var details = brief.Tasks.Where(part => !part.Matches("^(?:能不能|请|帮我|能否|麻烦|想|再|可以|给我|稍微|需要)*(?:优化|改善|改进|调整|提升|改好|完善)(?:一下|下|一点|一些|它|这个)?$")).ToList();
        if (rule is null)
        {
            const string target = "^(?:希望|想要|目标是|争取|最好能|需要|想)(?:能|可以|能够)?(?:让|使)?(.{2,})$|^(?:让|使)(.{2,})$";
            if (details.Count < 2 || details.Count == brief.Tasks.Count) return null;
            int index = details.FindIndex(part => part.Matches(target));
            if (index < 0) return null;
            var desired = details[index].Replacing(target, "$1$2");
            details.RemoveAt(index);
            var instruction = brief.Complete($"以「{desired}」为目标制定改进方案");
            if (instruction is null) return null;
            var draft = new Translation("制定改进方案", instruction + "\n\n根据现状找出最影响目标的因素，说明判断依据。按优先级给出具体改动，逐项说明如何对照改动前后的效果。", []);
            return draft.IsValidFor(input) ? draft.AddingPending(details, "现状与要求") : null;
        }
        var goal = rule.Goal;
        if (rule.Intent == "减少店铺差评")
        {
            if (topic.Matches("增加差评|提高差评|让差评变多")) return null;
            if (!topic.Matches("变多|增多|多了起来|越来越多|增加|升高|上升"))
                goal = "分析店铺收到差评的原因，提出减少差评的具体措施";
            details.RemoveAll(part => part.Matches("^(?:(?:我们|我的|我家|这家)?(?:店铺|店里|店|网店)的?)?(?:最近|近期)?的?差评(?:变多|增加|增多|太多|越来越多|多了起来)(?:了)?$|^(?:让|希望|想让|希望能让)?差评(?:变少|少一点|减少|降下来)(?:了)?$|^(?:如何|怎么|怎样)?(?:减少|降低)(?:店铺)?差评$"));
        }
        if (brief.Complete(goal) is not { } lead) return null;
        var output = new Translation(rule.Intent, lead + "\n\n" + rule.Method, []);
        return output.IsValidFor(input) ? output.AddingPending(details, "现状与目标") : null;
    }

    private static Translation? FromSpeech(string input, Brief brief)
    {
        if (input.Matches("只输出|只返回|不要扩写|别扩写|只改错别字|原样输出|一字不改|不要补充|不要追问|不追问|不用问|禁止提问|不要提问|直接给正文") || Assess(brief.Tasks, brief.Limits, input).Literal) return null;
        var instructions = new List<string>();
        var details = new List<string>();
        var methods = new List<string>();
        var title = "";
        var advice = SpokenRules.Value.FirstOrDefault(rule => rule.Intent == "解决问题")?.Pattern;
        foreach (var part in brief.Tasks)
        {
            var text = part.Replacing("^(?:(?:你|您)?(?:能不能|能否|可不可以|可以|麻烦|请|帮我|给我|替我|帮忙|帮咱|我需要你|我希望你|我想让你|我想请你|想请你|劳烦|能帮我|帮我把|然后|顺便|再帮我|最好能|不妨) *)+", "").Replacing("(?:可以吗|好不好|行吗|好吗|吗)$", "");
            bool isAdvice = advice != null && text.Matches(advice);
            var rule = text.Matches("^(?:不|别|只|禁止|无需|不要|保持|保留|避免|限制|先别|先不|暂不|最多|至少|目前|现在|因为|由于|希望|目标|想让|要求|最好|预算|时间|每天|每周|仅|必须|字数|面向|用途|对象|用来|用于|为了|注意|原样)") ? null : SpokenRules.Value.FirstOrDefault(r =>
                (r.Pattern == "@advice" ? isAdvice : text.Matches(r.Pattern)) && (r.Context is null || brief.Task.Matches(r.Context)));
            if (rule is null)
            {
                details.Add(part);
                continue;
            }
            var goal = rule.Pattern == "@advice" ? rule.Goal : text.Replacing(rule.Pattern, rule.Goal);
            if (rule.Intent == "解决问题" && instructions.Count != 0) continue;
            if (rule.Intent == "解决问题" && (brief.Tasks.Count == 1 || brief.Task.Matches("^(?:这个|那个|这件事|这个东西|这里)(?:我)?(?:不太满意|不满意|不太好|不行|不好用)?，"))) return null;
            if (!instructions.Contains(goal)) instructions.Add(goal);
            if (!methods.Contains(rule.Method)) methods.Add(rule.Method);
            title = rule.Intent;
        }
        if (instructions.Count == 0 || brief.Complete(string.Join("。", instructions)) is not { } lead) return null;
        var body = lead + "\n\n" + string.Join("\n", methods);
        var draft = new Translation(instructions.Count == 1 ? title : "整理多项任务", body, []);
        return draft.IsValidFor(input) ? draft.AddingPending(details, "背景与要求") : null;
    }

    public static Translation Translate(string input)
    {
        var draft = Draft(input);
        if (draft.Disposition != Disposition.Rewritten || draft.ReferenceIds.Count > 0 || draft.HasPending)
            return draft;
        var link = SpokenRules.Value.FirstOrDefault(rule => rule.Principle != null &&
            draft.Body.Contains(rule.Method, StringComparison.Ordinal));
        if (link?.Principle is not { } id || ReferenceLibrary.Methods.FirstOrDefault(it => it.Id == id) is not { } method)
            return draft;
        var excerpt = link.Method.Split('。')[0];
        return new Translation(draft.Title, draft.Body, [id],
            new Dictionary<string, string> { [id] = $"「{excerpt}」\n{method.Application}" });
    }

    private static Translation Draft(string input)
    {
        var result = Compose(input);
        if (result.Disposition != Disposition.Unchanged || RewritePolicy.ShouldReturnOriginal(input) ||
            input.Matches("不追问|不要提问|不用问|直接给正文|只输出|勿追问")) return result;
        var brief = new Brief(input);
        if (brief.Task.Rewrite(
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
        ) is { } action && brief.Complete(action) is { } body)
        {
            var rewrite = new Translation("整理口述需求", body, []);
            if (rewrite.IsValidFor(input)) return rewrite;
        }
        if (FromSpeech(input, brief) is { } spoken) return spoken;
        var question = input.Matches("不太满意|不满意|优化|改进|改善|不好用|没效果|不太好") ? "你最想改善哪一点，怎样才算达到预期？"
            : input.Matches("报错|出错|失败|异常|故障|不正常|有问题|坏了") ? "原本期待看到什么结果，实际发生了什么？" : "你希望我根据这段内容做什么，最后交付什么结果？";
        var answer = new Translation("需要补充", question, [], disposition: Disposition.Clarification);
        return answer.IsValidFor(input) ? answer : result;
    }

    private static Translation Compose(string input)
    {
        string original = input.Trim();
        if (original.Length == 0)
            return Translation.Unavailable;
        if (RewritePolicy.ShouldReturnOriginal(input))
            return Translation.Unchanged(input);

        var report = string.Join("，", RewritePolicy.Clauses(original));
        var bug = System.Text.RegularExpressions.Regex.Match(report, "(?i)^(?:((?:bug *修复|修复 *bug|故障修复|问题修复))，)?(?:请)?(?:帮我)?(?:检查|排查|看|查|分析)(?:一下|下)?([^，]{2,60})，(?:有)?用户(?:反馈|反映|说)[：: ]*([^，]+)(?:，(?:请)?(?:检查|排查|看|查|分析)(?:一下|下)?(?:是)?(?:什么问题|什么原因|怎么回事|原因))?$");
        if (bug.Success)
        {
            var symptom = bug.Groups[3].Value;
            var detail = symptom.Matches("^(?:发什么返[回还]什么|发什么回什么|输入什么返回什么|直接返回原文|原样返回)$") ? "无论输入什么内容，输出都与原文相同" : symptom;
            bool repair = bug.Groups[1].Success;
            var instruction = $"排查「{bug.Groups[2].Value}」的异常。用户反馈，{detail}。\n\n先用用户提供的样例复现，记录预期结果和实际输出。沿输入、处理和结果展示逐步检查，指出最早出现偏差的位置，并给出支持判断的证据。" + (repair ? "修复根因后，用原样例和正常用例做回归测试，报告修复前后的结果。" : "");
            var result = new Translation(repair ? "排查并修复故障" : "定位故障原因", instruction, []);
            if (result.IsValidFor(original)) return result;
        }
        var brief = new Brief(original);
        var match = Assess(brief.Tasks, brief.Limits, original);
        if (!match.Literal && brief.ReviewRequest(match.NoChanges) is { } review &&
            brief.Complete(review.Goal) is { } reviewGoal)
        {
            var reviewed = new Translation(review.Repair ? "排查并修复故障" : "明确检查目标", reviewGoal + "\n\n" + review.Check, []);
            if (reviewed.IsValidFor(original)) return reviewed;
        }
        if (!match.Literal && brief.Task.Rewrite(
            ("(?:为什么|为啥|怎么)(?:我)?(?:每次)?(.{1,45}?)(?:都|总是|一直)?(?:这么|那么|很|特别)?慢", "定位「$1」耗时过长的原因。请按操作步骤分别计时，区分已验证的瓶颈和待验证的推测，给出判断依据"),
            ("(.{1,50}?)(?:最近|运行起来|运行时|运行|用起来|用着|一直|老是|总是|特别|有点|很|太|非常|经常|又|偶尔){0,4}(?:卡顿|卡住|卡死|卡|慢|转圈|没反应|无响应)(?:了)?，(?:先|只)?(?:找找|找一下|找|查查|查一下|查|排查一下|排查|看看|分析一下|分析|定位)(?:一下)?(?:是什么|什么|下)?原因", "诊断「$1」响应迟缓的原因。先确认触发操作、环境和复现频率，再对各环节分别计时，区分已验证的瓶颈和待验证的猜测。列出每个判断的证据和下一步验证方法，先不修改代码"),
            ("(.{1,50}?)(?:最近|老是|一直|总是|经常|有点|很|太){0,4}(转圈|没反应|无响应|卡住|卡顿|卡|慢)(?:了)?，(?:咋回事|怎么回事|什么原因|为什么|怎么排查)", "排查「$1」出现「$2」的原因。按可能性列出原因和对应的验证操作，说明每一步看到什么现象可以排除哪种可能"),
            ("(?:发什么返[回还]什么|输入什么就?返回什么|发送什么就?返回什么)(?:，(?:完全|根本|都|就是)?(?:没[有做]?|不)(?:改写|变化|翻译))?", "排查改写工具的输出与输入完全相同的问题。用一条已知能改写的样例和一条自由口述对照测试，分别检查规则匹配、结果校验和界面显示，指出在哪一步退回原句及验证依据")
        ) is { } diagnosis && brief.Complete(diagnosis) is { } diagnosisBody)
        {
            var diagnostic = new Translation("定位问题原因", diagnosisBody, []);
            if (diagnostic.IsValidFor(original)) return diagnostic;
        }
        var candidate = Rewrite(original, brief, match);
        bool valid = candidate.IsValidFor(original);
        if ((!valid || candidate.ReferenceIds.Count == 0) && !match.Literal && Outcome(original, brief) is { } outcome) return outcome;
        if (valid && (candidate.Disposition == Disposition.Clarification || candidate.ReferenceIds.Count != 0))
            return candidate;

        if (!match.Literal && !match.Direct && brief.GoalOutcome() is { } frame &&
            brief.Complete(frame.Goal) is { } goal && ReferenceLibrary.Get(["goalOutcome"]).FirstOrDefault() is { } reference)
        {
            var output = new Translation("明确交付结果", goal + "\n\n" + frame.Check, [reference.Id],
                new Dictionary<string, string> { [reference.Id] = $"「{frame.Check}」\n{reference.Application}" });
            if (output.IsValidFor(original))
                return output;
        }

        if (valid) return candidate;
        if (!match.Literal && IndependentTasks(original, commas: true) is { } split && split.IsValidFor(original))
            return split;
        if (match.Literal || match.Direct || brief.Tasks.Count != 1)
            return Translation.Unchanged(input);
        var task = brief.Tasks[0];
        Translation fallback;
        if (task.Matches("^(?:做|列|写|整理|生成)(?:一份|个|一个)?清单$"))
            fallback = new("需要补充", "这份清单要用来核对什么？", [], disposition: Disposition.Clarification);
        else if (task.Rewrite(
            ("(?:设计|做|生成|制作)(?:一个|个|一款)?(.{0,50}(?:logo|标志|图标|海报))", "为「$1」提出视觉设计方案，说明主体、配色和构图如何体现用途，并给出可直接用于出图的描述"),
            ("(?:开发|写|搭建|创建|做|制作|设计)(?:一个|个|一款|一套)?(.{1,60}(?:软件|网页|网站|小程序|系统|工具|应用|app|脚本|插件))", "实现「$1」的最小可用版本，先说明核心使用流程，再给出实现和验证步骤"),
            ("(?:制作|做|生成|创建|写|拟定|准备|设计)(?:一个|一份|一套|个|一张|一篇|一款)?(.{2,60})", "交付「$1」，围绕实际用途组织内容，标明需要我确认的信息，并给出检查成品是否符合要求的具体标准")
        ) is { } action && brief.Complete(action) is { } body)
            fallback = new("明确交付要求", body, []);
        else return Translation.Unchanged(input);
        return fallback.IsValidFor(original) ? fallback : Translation.Unchanged(input);
    }

    // A pasted old result can contain the original request between its goal and method.
    // Recompose both paragraphs only if the middle adds no new requirement.
    private static Translation? Recast(string input)
    {
        bool speed = input.EndsWith(SpeedMethod, StringComparison.Ordinal);
        string end = speed ? SpeedMethod : CrashMethod;
        if (!input.EndsWith(end, StringComparison.Ordinal))
            return null;

        string seed = input[..^end.Length].Trim();
        int stop = seed.IndexOf('。');
        if (stop < 0)
            return Translation.Unavailable;

        string start = seed[..(stop + 1)];
        string middle = seed[(stop + 1)..].Trim();
        if (middle.Length != 0 &&
            (middle.EndsWith(end, StringComparison.Ordinal) || Translate(middle).Prompt != start + "\n\n" + end))
            return Translation.Unavailable;

        var goal = speed
            ? start.Rewrite(
                ("把用户卡住的那一步加速 100 倍(，.+)?。", "以当前最耗时的操作为目标，挑战 100 倍提速$1。"),
                ("把(「[^」]+」)加速 100 倍(，.+)?。", "针对$1挑战 100 倍提速$2。"))
            : start.Rewrite(
                ("让这类闪退以后都不再发生(，.+)?。", "从根因上消除同一类闪退$1。"),
                ("修复(「[^」]+」)时的闪退，防止同类问题复发(，.+)?。", "从根因上消除$1触发的同类闪退$2。"));
        if (goal is null)
            return Translation.Unavailable;

        string method = speed
            ? "优先跳过不必要的整段计算。在同一环境用同一输入对比优化前后的总耗时，确认结果一致，再给出实际倍数。"
            : "复现故障后，追踪不同入口共有的异常条件并修复。给每个受影响的入口补上回归测试，验证修复前失败、修复后通过。";
        string[] ids = speed ? ["ambition", "benchmark"] : ["wishPrevent", "rootCause"];
        string body = goal + "\n\n" + method;
        if (!RewritePolicy.Accepts(input, body))
            return Translation.Unavailable;

        var notes = ReferenceLibrary.Get(ids).ToDictionary(reference => reference.Id,
            reference => $"「{(reference.Id == ids[0] ? goal : method)}」\n{reference.Application}");
        return new Translation(speed ? "挑战性能上限" : "预防闪退", body, ids, notes);
    }

    private static Translation? IndependentTasks(string source, bool commas = false)
    {
        const string connector = """(?:顺便|另外|还有一件事|还有就是|再帮我|然后|接着|同时|并且|最后|其次|再(?=写|做|帮|把|设计|开发|整理|分析|生成|回复|检查|优化|修复|列|给|准备)|以及)[：:\s]*(?:帮我|麻烦你|请)?""";
        const string number = """(?:[0-9]{1,2}(?:[、）)]|[.](?![0-9]))|第[一二三四五六七八九十]+[项点步]?[、：:])\s*""";
        const string action = """^(?:先做|先写|先把|先帮我|把|将|回复|回一下|答复|写|做|准备|整理|对比|核对|策划|规划|制作|修复|调整|修改|设计|开发|搭建|生成|创建|分析|检查|排查|优化|总结|提炼|列出|翻译|剪辑|剪短|精简|导出|润色|拟定|画|起草|处理|改写|提取|制定|编写|完成|计算|统计|输出|给我写|给我做).+""";
        var groups = new List<List<string>>();
        bool hasAction = false;
        foreach (var sentence in RewritePolicy.Clauses(source, sentencesOnly: true))
        {
            int index = 0;
            foreach (var clause in RewritePolicy.Clauses(sentence))
            {
                bool numbered = clause.Matches("^" + number);
                var plain = clause.Replacing("^" + number, "").Trim();
                bool linked = plain.Matches("^" + connector + ".+");
                var part = linked ? plain.Replacing("^" + connector, "").Trim() : plain;
                var core = RewritePolicy.StripSpeech(part);
                bool starts = core.Matches(action);
                bool separate = numbered || (linked && (starts || plain.Matches("^(?:另外|顺便|再帮我|还有一件事)"))) || (hasAction && starts && (index == 0 || commas));
                if (groups.Count == 0 || (separate && !core.Matches("^(?:不要|别|不许|不能|不改|不动|不对|改口|保持|保留|只|必须|确保|禁止|限制|最多|至少|字数|总预算|预算|主题|要求|用来|目的是|说错了|我是说|而是|算了|改成这样)")))
                {
                    groups.Add([part.Length == 0 ? clause : part]);
                    hasAction = starts;
                }
                else
                {
                    groups[^1].Add(clause);
                    hasAction |= starts;
                }
                index++;
            }
        }
        if (groups.Count <= 1) return null;
        var paragraphs = new List<string>();
        var pending = new List<string>();
        var ids = new List<string>();
        var applications = new Dictionary<string, string>();
        foreach (var group in groups)
        {
            var rawTask = string.Join("，", group);
            var task = group == groups[0] ? rawTask.Replacing("^先(?=帮我|设计|做|写|把|开发)", "") : rawTask;
            var piece = Translate(task);
            if (piece.Disposition != Disposition.Rewritten || !piece.IsValidFor(task))
            {
                var question = piece.Disposition == Disposition.Clarification ? piece.Body : "希望得到什么具体结果？";
                pending.Add($"「{task}」{question}");
                continue;
            }
            foreach (var paragraph in piece.Body.Split("\n\n"))
            {
                if (!paragraphs.Contains(paragraph))
                    paragraphs.Add(paragraph);
            }
            foreach (var id in piece.ReferenceIds)
            {
                if (ids.Count == 3 || ids.Contains(id))
                    continue;
                ids.Add(id);
                if (piece.ReferenceApplications?.TryGetValue(id, out var application) == true)
                    applications[id] = application;
            }
        }

        if (paragraphs.Count == 0)
            return new Translation("需要补充", "请先说明各项任务分别需要交付什么结果？", [], disposition: Disposition.Clarification);
        string body = string.Join("\n\n", paragraphs);
        return RewritePolicy.Accepts(source, body)
            ? new Translation("整理多项任务", body, ids, applications).AddingPending(pending)
            : Translation.Unavailable;
    }

    private static Translation Rewrite(string original, Brief brief, Assessment match)
    {
        if (Recast(original) is { } alternate)
            return alternate;
        if (!match.Literal && IndependentTasks(original) is { } combined)
            return combined;

        var intents = match.Intents;
        bool Has(string pattern) => brief.Focus.Matches(pattern);
        if (brief.Clarification() is { } question)
            return RewritePolicy.Accepts(original, question)
                ? new Translation("需要补充", question, [], disposition: Disposition.Clarification)
                : Translation.Unavailable;

        Translation Result(string title, string instruction = "", string[]? ids = null,
            string? goal = null, Dictionary<string, string>? excerpts = null,
            Dictionary<string, string>? applications = null)
        {
            var lead = brief.Complete(goal ?? brief.Compose());
            if (lead is null)
                return Translation.Unavailable;

            string body = instruction.Length == 0 ? lead : lead + "\n\n" + instruction;
            if (!RewritePolicy.Accepts(original, body))
                return Translation.Unavailable;

            ids ??= [];
            applications ??= new Dictionary<string, string>();
            foreach (var reference in ReferenceLibrary.Get(ids))
            {
                if (applications.ContainsKey(reference.Id))
                    continue;
                string excerpt = excerpts?.GetValueOrDefault(reference.Id) ?? instruction;
                if (excerpt.Length != 0)
                    applications[reference.Id] = $"「{excerpt}」\n{reference.Application}";
            }
            return new Translation(title, body, ids, applications.Count != 0 ? applications : null);
        }

        if (intents.Contains(Intent.MediaTrimming) && brief.MediaCut() is { } cut)
        {
            if (match.Advisory)
                return Result("先列出剪辑建议", goal: $"只提出剪辑方案，说明如何做到：{cut.Goal}");
            if (!cut.Open || match.Direct || match.Literal)
                return Result("按要求剪辑", goal: cut.Goal);
            const string method = "保留核心内容和必要的衔接，优先剪去无关、重复或过长的停顿。需要卡到具体时长时，先确认目标。";
            return Result("精简素材时长", method, ["subtract"], goal: cut.Goal);
        }

        if (brief.Tasks.Count == 0 || match.Literal)
            return Result("明确要求");
        if (intents.Contains(Intent.Reply) && brief.Reply() is { } reply)
        {
            if (match.Direct || reply.HasPurpose)
                return Result("拟好沟通回复", goal: reply.Draft);
            const string alignment = "先用你自己的话说说，你觉得我想让对方知道什么、看完后做什么";
            string recipient = reply.Recipient is null ? "" : "给" + reply.Recipient;
            string context = $"如果还没看到{reply.Subject}，请先让我贴上原文";
            string goal = string.Join("。", new[] { $"动笔前，{alignment}", context, $"等我确认后，再{recipient}写{reply.Form}" }.Concat(reply.Details));
            return Result("先确认回复目的", ids: ["restate"], goal: goal,
                excerpts: new() { ["restate"] = alignment });
        }

        const string interview = "先问我问题，一次问一个";
        if (intents.Contains(Intent.Briefing) && brief.Presentation() is { } briefing)
        {
            if (match.Direct || (briefing.Audience && briefing.Outcome))
                return Result("组织汇报内容", goal: briefing.Draft);

            var questions = new List<string>();
            if (!briefing.Audience)
                questions.Add("内容讲给谁听");
            if (!briefing.Outcome)
                questions.Add("希望他们听完后做什么");
            string outline = briefing.Name.Matches("PPT|幻灯片|演示文稿|演示稿") ? "逐页大纲" : "大纲";
            string goal = string.Join("。", new[] { interview, $"问清楚{string.Join("、", questions)}，再列出{briefing.Name}的{outline}" }.Concat(briefing.Known));
            return Result("先访谈，再列大纲", ids: ["interview"], goal: goal,
                excerpts: new() { ["interview"] = interview });
        }

        if (intents.Contains(Intent.Planning) && brief.Planning() is { } plan)
        {
            if (match.Direct || plan.Questions.Count == 0)
                return Result("拟定行动方案", goal: plan.Draft);
            string goal = string.Join("。", new[] { interview, $"弄清{string.Join("、", plan.Questions)}，再给出{plan.Name}的分阶段行动方案" }.Concat(plan.Known));
            return Result("先访谈，再定方案", ids: ["interview"], goal: goal,
                excerpts: new() { ["interview"] = interview });
        }

        bool review = match.Advisory || match.NoChanges;
        bool simplify = match.Simplify;
        if (intents.Contains(Intent.MediaPacing) && !review)
            return Result("调整节奏", "按实际速度完整播放一遍，检查过渡是否自然、关键信息是否来得及看清或听清。", ["prove"]);

        if (match.Direct && !intents.Contains(Intent.Fault) && !intents.Contains(Intent.Performance) && brief.Compose() is not null)
            return Result("明确要求");

        if (intents.Contains(Intent.Writing) && (!intents.Contains(Intent.Fault) || brief.Task.Matches("润色|改写|重写")))
        {
            if (review)
                return Result("梳理表达思路", "从读者的角度看，哪句话最容易让人误解？结合原文或具体场景，说明怎样表达更准确。", ["sharpen"]);
            if (simplify)
                return Result("精简文字", "先保住读者必须知道的信息和下一步要做的事。删去铺垫、重复和空话，保留原意、数字和语气。", ["subtract"]);
            return Result("打磨表达", "让读者第一眼就明白重点。用具体的动作和细节代替空泛的形容词，事实和数字以给定材料为准。", ["raw"]);
        }

        if (intents.Contains(Intent.Fault))
        {
            bool crash = Has("闪退|崩溃|崩了|异常退出|突然退出|自动退出|crash");
            bool fix = !review && Has("修复|修好|修一下|(?:只|仅)修|解决|处理掉|优化|消除|改好|改掉|避免|别再|不再|不要.{0,4}(发生|出现|闪退|崩溃|报错)|fix");
            bool limitedRepair = Has("最小(?:改动|修复|范围)|(?:只|仅).{0,4}(?:修|处理|针对)|别大改|不要大改|(?:不要|别|不用).{0,4}(?:扩大|重构|测试|多余路径|其他路径)");
            string title = fix ? (crash ? "修复闪退" : "修复故障") : (crash ? "排查闪退原因" : "定位故障原因");
            const string diagnose = "找出能稳定复现问题的最短操作路径，对照日志和调用栈定位原因。无法复现时，说明还缺哪些线索。";
            bool logsOnly = Has("(?:只|仅).{0,15}(?:看|查看|读|分析).{0,20}日志|不要复现|别复现");
            bool prevent = crash && !review && !limitedRepair && !logsOnly;
            var action = brief.Fault(prevent, fix, logsOnly);
            if (action is null)
                return Translation.Unavailable;

            if (prevent)
                return Result("让闪退不再复发", CrashMethod, ["wishPrevent", "rootCause"], goal: action,
                    excerpts: new() { ["wishPrevent"] = action, ["rootCause"] = RootCause });

            if (!fix || logsOnly)
            {
                const string evidence = "区分已确认的事实和待验证的猜测";
                if (logsOnly)
                    return Result(title, $"指出支持判断的日志行，{evidence}。", ["sharpen"], goal: action);
                string boundary = match.NoChanges ? "" : "，暂不改动代码";
                return Result(title, diagnose + $"\n先给出排查结论，{evidence}{boundary}。", ["repro", "sharpen"], goal: action,
                    excerpts: new() { ["repro"] = diagnose, ["sharpen"] = evidence });
            }

            if (limitedRepair)
                return Result(title, "沿调用链找到最早出现异常的位置，只改动引发故障的部分。", ["rootCause"], goal: action);

            const string verify = "针对根因做最小修复，用同一路径验证修复前会失败、修复后能通过，再检查相邻的正常流程。";
            return Result(title, diagnose + "\n" + verify, ["repro", "prove"], goal: action,
                excerpts: new() { ["repro"] = diagnose, ["prove"] = verify });
        }

        if (intents.Contains(Intent.Performance))
        {
            if (match.MeasurementOnly && brief.BaselineMeasurement() is { } goal)
                return Result("测量当前性能", "用同一输入和环境重复测量，给出测量条件、中位数和波动范围。", ["benchmark"], goal: goal);

            bool limit = Has("(?:只要|只需|只想|就想).{0,6}(?:快一点|加快一点|加速一点)|稍微(?:加快|优化|提速|快|改善|调)|小幅|微调|一点就(?:好|行|够)|别大改|不要大改|(?:不要|不用|别|无需|不必|不需要|不求|不追求|不超过).{0,8}(?:夸张|重构|极限|倍|激进)");
            if (brief.Performance(review, limit) is not { } performance)
                return Translation.Unavailable;

            if (review)
            {
                const string reviewMeasure = "说明如何测量完整流程的耗时，怎样判断瓶颈在哪里。";
                const string evidence = "标出还需要实测的判断";
                return Result("评估提速空间", reviewMeasure + $"按预期收益和改动风险给方案排序，{evidence}。",
                    ["benchmark", "sharpen"], goal: performance.Goal,
                    excerpts: new() { ["benchmark"] = reviewMeasure, ["sharpen"] = evidence });
            }

            const string benchmark = "把提速落到用户完成操作的实际耗时，比较改动前后，并汇报实测结果。";
            if (!limit && (!performance.Measured || Has("""[百千万十]\s*倍|[0-9]{2,}\s*[x×倍]""")))
            {
                string ambition = performance.Measured
                    ? $"「{SkipWork}」\n沿用指定的挑战目标，寻找可以整段省掉的工作。"
                    : $"「{performance.Goal}」\n把模糊的提速愿望改成 100 倍的挑战目标，促使 AI 寻找可以整段省掉的工作。";
                return Result("挑战性能上限", SpeedMethod, ["ambition", "benchmark"], goal: performance.Goal,
                    applications: new() { ["ambition"] = ambition, ["benchmark"] = $"「{SpeedCheck}」\n{benchmark}" });
            }

            const string measure = "改完用相同输入和环境复测";
            const string verify = "先测用户在这一步实际要等多久，找到主要瓶颈。" + measure + "，核对输出并报告实际耗时。";
            return Result("优化实际耗时", verify, ["benchmark"], goal: performance.Goal,
                applications: new() { ["benchmark"] = $"「{measure}」\n{benchmark}" });
        }

        if (intents.Contains(Intent.Interface))
        {
            bool subjective = Has("高级|好看|太丑|难看|美观|舒服|顺手|拥挤|自然|质感|更清楚|更清晰|更直观|更流畅|改进|优化|改善|调整一下");
            if (!simplify && !subjective)
                return Result("明确要求");

            string focus = brief.Task.Matches("一眼(?:就能)?(?:先)?看到|(?:让|使)(?:人|用户|读者|访客)先看")
                ? "用字号、位置或对比度突出重点。"
                : "先明确用户第一眼该看到什么、下一步该做什么。";
            string action = simplify
                ? "找出抢占注意力的次要信息，用合并、隐藏或删除减少干扰，保留关键操作。"
                : "从字号层级、留白、对比度和操作反馈里，挑最影响使用体验的地方入手。";
            bool designReview = review || brief.Limits.Any(limit => limit.Matches("^(?:先别|暂不|先不|不要|别|不许|禁止|不)(?:修改|改动|改|动)(?:任何|整个|整套|现有|当前|这个|这套)?(?:代码|源码|界面|页面|排版|布局|设计|UI)$"));
            string check = designReview ? "结合具体位置说明理由，先给出设计建议。" : "在实际尺寸下检查阅读顺序和操作是否顺手。";
            return Result(designReview ? "梳理设计思路" : (simplify ? "精简界面" : "优化视觉层级"),
                focus + action + check, simplify ? ["reframe", "subtract"] : ["reframe"],
                excerpts: new() { ["reframe"] = simplify ? focus : action, ["subtract"] = action });
        }

        if (intents.Contains(Intent.Evidence))
        {
            const string evidence = "从原始材料出发，让每个关键判断都能追溯到具体证据。";
            const string uncertainty = "把事实和推测分开，证据不足的地方明确标出。";
            return Result("提炼关键结论", evidence + uncertainty, ["raw", "sharpen"],
                excerpts: new() { ["raw"] = evidence, ["sharpen"] = uncertainty });
        }

        return Result("明确要求");
    }
}
