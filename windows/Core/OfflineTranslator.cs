using static PromptMythmaker.Core.MatchingPolicy;

namespace PromptMythmaker.Core;

public static class OfflineTranslator
{
    private const string SpeedCheck = "用相同输入和环境实测改动前后的完整耗时";
    private const string SkipWork = "找出哪些工作能整段省掉。";
    private const string SpeedMethod = SkipWork + SpeedCheck + "，核对输出正确，报告实际提速倍数。";
    private const string RootCause = "找出所有会进入同一异常状态的路径，修掉共同根因";
    private const string CrashMethod = "先复现这次闪退，" + RootCause + "。用回归测试验证原来的操作在修复前会触发闪退，修复后这些路径都能正常完成。";

    public static Translation Translate(string input)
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
        var candidate = Rewrite(original, brief, match);
        bool valid = candidate.IsValidFor(original);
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
