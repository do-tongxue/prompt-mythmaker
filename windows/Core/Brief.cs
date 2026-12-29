using System.Text.RegularExpressions;

namespace PromptMythmaker.Core;

// Compose local instructions from actions, objects and constraints.
internal sealed partial class Brief
{
    internal IReadOnlyList<string> Tasks { get; }
    internal IReadOnlyList<string> Limits { get; }
    internal string Focus { get; }
    internal string Task => string.Join("，", Tasks);

    internal Brief(string input)
    {
        var tasks = new List<string>();
        var limits = new List<string>();
        var corrected = new List<string>();
        foreach (string raw in RewritePolicy.Clauses(input))
        {
            string part = RewritePolicy.StripSpeech(raw).Trim();
            if (part.Matches("^(?:说错了|算了|不对|我是说|而是|改成这样)"))
            {
                if (tasks.Count != 0)
                    corrected = new List<string>(tasks);
                tasks.Clear();
                part = part.Replacing("""^(?:说错了|算了|不对|我是说|而是|改成这样)[：:\s]*""", "");
            }

            if (part.Length == 0)
                continue;
            if (part.Matches("^(?:不要|别|不能)(?:让它|让这个问题)?再?(?:发生|出现|复发|闪退|崩溃)(?:了|这个闪退|这种情况)?$") &&
                tasks.Any(task => task.Matches("闪退|崩溃|异常退出")))
                continue;

            if (corrected.Count != 0)
            {
                // A spoken correction solely to a measurement keeps the previous object.
                const string measure = """[0-9零一二两三四五六七八九十百千万.]+\s*(?:倍|毫秒|秒|分钟|ms|%|％)""";
                string previous = corrected[^1];
                // Foundation returns the first match for this regular expression.
                Match range = previous.Find(measure);
                if (part.Matches("^" + measure + "(?:就[好行够]|即可)?$") && range.Success)
                {
                    tasks = corrected.Take(corrected.Count - 1).ToList();
                    part = previous[..range.Index] + part.Replacing("(?:就[好行够]|即可)$", "");
                }
                corrected.Clear();
            }

            if (part.Matches("^(?:也?(?:不要|不能|不改|不动|不碰|别|不许|不含|不做|不推断|不允许|不需要|不用|不得|不准|无需|禁止|暂不|先别|先不|不追问|不提问)|必须|仅限|只允许|保持|保留|原样保留|仍需|确保|前提是|排除|限制|最多|至少|仅输出|只给|只输出|只返回|总预算)(?!再?(?:发生|出现|闪退|崩溃))|^(?:先直接|先|直接)(?:给|列|输出|返回)(?:正文|草稿|成稿|回信|回复|大纲|PPT)$|(?:不动|别动|不要改|别改|保持不变|别删)$"))
            {
                if (!limits.Contains(part))
                    limits.Add(part);
            }
            else if (!tasks.Contains(part))
            {
                tasks.Add(part);
            }
        }

        Tasks = tasks;
        Limits = limits;
        Focus = string.Join("，", tasks.Concat(limits));
    }

    // A hard limit can survive verbatim. An isolated limit must itself be rewritten.
    internal string? Complete(string? action)
    {
        if (Tasks.Count == 0)
        {
            var converted = Limits.Select(Constraint).OfType<string>().ToArray();
            return converted.Length != 0 && converted.Length == Limits.Count
                ? string.Join("，", converted) + "。"
                : null;
        }

        if (string.IsNullOrEmpty(action))
            return null;

        var clauses = new List<string> { action };
        foreach (var limit in Limits)
        {
            string detail = Constraint(limit) ?? limit;
            if (!clauses.Contains(detail))
                clauses.Add(detail);
        }
        return string.Join("，", clauses) + "。";
    }

    // Every independent action must be understood before replacing the original.
    internal string? Compose()
    {
        if (Tasks.Count == 2 && Tasks[0] == "复制一份" &&
            Tasks[1].Rewrite(("""(?:把|将)?它改名为\s*(.+)""", "创建副本并将副本命名为 $1")) is { } rename)
            return rename;

        var actions = new List<string>();
        foreach (var part in Tasks)
        {
            var fresh = Rephrase(part);
            if (fresh is null)
                return null;
            if (!actions.Contains(fresh))
                actions.Add(fresh);
        }
        return string.Join("，", actions);
    }

    internal string? Clarification()
    {
        const string context = "^(?:我|我们)?(?:等会儿?|待会儿?|一会儿?|今天|明天|马上|稍后|之后)?(?:要|得|准备|打算|用来)?(?:发给|交给|给|提交给).+";
        if (Tasks.Count == 0 || !Tasks.Skip(1).All(task => task.Matches(context)))
            return null;

        string first = Tasks[0];
        const string item = "(?:这个|这份|这段|这张|那个|那份|那段|那张|一下)?(文件|文档|表格|材料|内容|图片|视频|东西|这件事)";
        const string vagueAction = "(?:弄一弄|搞一搞|弄|搞|处理|改|调整|改一下|处理一下)(?:一下|下|好|一点)?";
        var subject = first.Rewrite(
            ("(?:把|将)?" + item + "(?:你)?(?:帮我|给我|帮忙)?" + vagueAction, "$1"),
            (vagueAction + item, "$1"));

        if (subject is not null)
            return $"你需要我怎么处理{subject}？";
        if (first.Matches("^" + vagueAction + "$"))
            return "你希望我具体做什么？";
        if (first.Matches("^(?:优化|改善|完善)(?:一下|一点)?$"))
            return "你希望优先改善什么？";
        return null;
    }

    private IEnumerable<string> Details(string remainder) =>
        Tasks.Skip(1).Prepend(remainder.Replacing("""^[：:，\s]+""", "")).Where(detail => detail.Length != 0);

    internal (string Draft, string? Recipient, string Subject, string Form, string[] Details, bool HasPurpose)? Reply()
    {
        if (Tasks.Count == 0)
            return null;

        string original = Tasks[0];
        Match languageRange = original.Find(MatchingPolicy.LanguagePrefix);
        string? language = languageRange.Success ? languageRange.Value[1..].Trim() : null;
        string first = languageRange.Success ? original[languageRange.Length..] : original;
        const string lead = "(?:我(?:们)?(?:需要|准备|得|要)|可以帮我|能帮我|直接|先)*(?:(?:我(?:们)?)?(?:该|要)?(?:怎么|如何|怎样))?";
        const string action = "(?:回复|回覆|答复|回应|回)(?:一下|下|一封|封|一条|条|一?个)?";
        const string medium = "(?:电子邮件|电邮|邮件|来信|信件|微信(?:消息)?|私信|短信|消息|留言|评论)";
        const string named = lead + "(?:给|向)(.{1,20}?)" + action + """\s*(""" + medium + ")?(.*)";
        const string plain = lead + action + "(.*?" + medium + ")(.*)";
        const string reverse = "(.*?" + medium + ")(?:我|我们)?(?:该|要|可以)?(?:怎么|如何|怎样)" + action + """\s*""";
        const string person = lead + action + """(.{1,16}?)(?:[：:]\s*(.*))?""";
        var subject = first.Rewrite((named, "$2"), (plain, "$1"), (reverse, "$1"), (person, ""));
        var remainder = first.Rewrite((named, "$3"), (plain, "$2"), (reverse, ""), (person, "$2"));
        if (subject is null || remainder is null)
            return null;

        var recipient = first.Rewrite((named, "$1")) ?? (subject.Length == 0 ? first.Rewrite((person, "$1")) : null);
        string reference = subject.Length == 0 ? "对方的原话" : subject;
        string form = subject.Matches("邮件|电邮|来信|信件") ? "回信" : "回复";
        string basis = recipient is null ? $"根据{reference}拟好{form}" : $"为{recipient}拟一份{form}";
        var details = Details(remainder).ToArray();
        const string intent = "^(?:要|务必|请|先)?(?:说|告诉|告知|说明|表示|确认|同意|拒绝|接受|婉拒|答应|道歉|致歉|致谢|感谢|邀请|请对方|让对方|约|问|目的|主要是|我想让|我希望)";
        bool hasPurpose = details.Any(detail => detail.Matches(intent));
        IEnumerable<string> instructions = details.Select(detail => detail.Rewrite(
            ("""(?:要|请)?(?:说|告诉|告知|说明)(?:对方|收件人|客户)?(?:[：:]\s*)?(.+)""", "正文需要传达：$1"),
            ("(?:语气|措辞)(?:请|要)?(?:稍微)?(.+?)(?:一点儿?|点)?", "措辞保持$1"),
            ("(确认|同意|接受|拒绝|婉拒|答应|感谢|致歉|邀请|询问)(.+)", "在回信中就$2表达$1")) ?? detail);
        if (language is not null)
            instructions = instructions.Prepend($"全文使用{language}");

        var known = instructions.ToArray();
        return (string.Join("。", known.Prepend(basis)), recipient, reference, form, known, hasPurpose);
    }

    internal (string Draft, string Name, string[] Known, bool Audience, bool Outcome)? Presentation()
    {
        if (Tasks.Count == 0)
            return null;
        string first = Tasks[0];
        const string lead = "(?:可以帮我|能帮我|我(?:们)?(?:需要|准备|要|得)|需要|直接|先)*";
        const string create = """(?:制作|准备|设计|生成|策划|拟|列|写|出|做|组织|筹备|搭|梳理)(?:一下|下)?\s*(?:一?(?:个|份|套|次|场))?\s*""";
        const string medium = """PPT(?![A-Za-z0-9_])|幻灯片|演示文稿|演示稿|汇报稿|提案|演讲稿|讲稿|演讲|讲座|路演|答辩|述职|分享会|宣讲|汇报(?!\s*(?:PPT|幻灯片|演示文稿|演示稿))""";
        const string deliverable = "(.*?(?:" + medium + """)(?:\s*大纲)?)(.*)""";
        const string named = lead + "(?:给|为|面向)(.+?)" + create + deliverable;
        const string plain = lead + create + deliverable;
        var basis = first.Rewrite((named, "为$1组织$2"), (plain, "组织$1"));
        var name = first.Rewrite((named, "$2"), (plain, "$1"));
        var remainder = first.Rewrite((named, "$3"), (plain, "$2"));
        if (basis is null || name is null || remainder is null)
            return null;

        var namedAudience = first.Rewrite((named, "$1"));
        var details = Details(remainder).ToArray();
        string context = string.Join("，", details);
        bool audience = namedAudience is not null || context.Matches("(?:听众|受众|对象|观众)(?:是|为|[：:])|(?:讲|汇报|展示)给|(?:给|向|面向).{1,20}(?:汇报|讲|展示)");
        bool outcome = context.Matches("(?:目的|目标|诉求)(?:是|为|[：:])|(?:为了|争取|申请|促使|说服|希望|让|请).{1,26}(?:批准|同意|决定|了解|做出|采取|行动|签字|确认|通过|支持)|(?:申请|争取).{1,16}(?:经费|预算|立项|资源|支持)");
        var instructions = details.Select(detail => detail.Rewrite(
            ("争取(?:听众|对方|老板|领导)?批准(.+)", "向听众说明为什么应当批准$1"),
            ("(申请|争取)(.+)", "围绕如何获得$2组织论证"),
            ("(?:目的|目标|诉求)(?:是|为|[：:])(.+)", "汇报要达成的结果是$1"),
            ("(?:主题|话题)(?:是|为|[：:])(.+)", "围绕$1组织汇报内容"),
            ("(?:听众|受众|对象|观众)(?:是|为|[：:])(.+)", "面向$1开展汇报")) ?? detail).ToArray();
        var known = namedAudience is null ? instructions : instructions.Prepend($"听众是{namedAudience}").ToArray();
        return (string.Join("。", instructions.Prepend(basis)), name.Replacing("""\s*大纲$""", ""), known, audience, outcome);
    }

    internal (string Draft, string Name, string[] Known, IReadOnlyList<string> Questions)? Planning()
    {
        if (Tasks.Count == 0)
            return null;
        string first = Tasks[0];
        const string action = """(?:可以帮我|能帮我|我(?:们)?(?:需要|准备|要|得)|需要|直接|先)*(?:制定|制订|拟定|规划|策划|安排|设计|做|写|准备|筹备|组织|举办|办|列|出|弄)(?:一下|下)?\s*(?:一?(?:个|份|套|场|次))?\s*""";
        const string item = "(.*?(?:计划|规划|方案|培训|活动|发布会|课程|旅程|行程|路线|旅行|会议|工作坊))(.*)";
        const string scheduled = "(这个月|下个月|本月|下月|本周|下周|今年|明年|明天|后天)(?:我|我们)?(?:想|打算|准备)?(?:办|举办|组织|开展|安排|筹划|策划)(?:一?(?:个|份|套|场|次))?" + item;
        const string delegated = "(?:为|给)(.{1,20}?)" + action + item;
        var name = first.Rewrite((delegated, "$2"), (action + item, "$1"), (scheduled, "$2"));
        var after = first.Rewrite((delegated, "$3"), (action + item, "$2"), (scheduled, "$3"));
        if (name is null || after is null)
            return null;

        var time = first.Rewrite((scheduled, "$1"));
        var recipient = first.Rewrite((delegated, "$1"));
        var details = Tasks.Skip(1).Where(task => !task.Matches("^(?:规划|策划|安排|设计)(?:一下|下)?$"))
            .Prepend(after.Replacing("""^[：:，\s]+""", "")).Where(detail => detail.Length != 0).ToArray();
        string context = string.Join("，", details.Prepend(name).Concat(Limits));
        bool outcome = context.Matches("(?:目的|目标|预期)(?:是|为|[:：])|为了|以.+为目标|希望.{0,20}(?:达到|完成|学会|提升|掌握|能)|让.{0,20}(?:会|能|学会|掌握)");
        bool audience = context.Matches("""(?:新员工|入职|团队|组内|部门|学生|初学者|学员|客户|同事|家人|小朋友|亲子)|(?:参与者|对象|受众|听众|人数)(?:是|为|[:：])|(?:给|为|面向).{1,16}(?:安排|设计|参加|开展)|[0-9一二三四五六七八九十]+\s*(?:个人|人|名)""");
        bool boundary = time is not null || context.Matches("""预算|上限|资源|期限|截止|天内|周内|月内|每天|每周|本周|下周|本月|下月|[0-9零一二两三四五六七八九十百]+\s*(?:分钟|小时|天|周|个月|元)""");
        var questions = new List<string>();
        if (!outcome)
            questions.Add("希望最终达成什么结果");
        if (!audience)
            questions.Add("哪些人会参与或使用这个方案");
        if (!boundary)
            questions.Add("有哪些时间、预算或资源限制");

        var known = new List<string>();
        if (time is not null)
            known.Add($"时间安排在{time}");
        if (recipient is not null)
            known.Add($"方案供{recipient}使用");
        known.AddRange(details.Select(detail => detail.Rewrite(
            ("(?:目的|目标|预期)(?:是|为|[:：])(.+)", "预期成果是$1"),
            ("(?:参与者|对象|受众)(?:是|为|[:：])(.+)", "面向$1设计"),
            ("(?:总)?预算(?:是|为|[:：])?(.+)", "资金预算为$1"),
            ("每天(.+)", "按每日$1安排"),
            ("每周(.+)", "按每周可用的$1安排")) ?? detail));
        return (string.Join("。", known.Prepend($"为{name}给出分阶段的行动安排")), name, known.ToArray(), questions);
    }

    internal string? BaselineMeasurement()
    {
        const string measure = "(?:先|只|仅)?(?:实际)?(?:测量|测一下|测下|测试|测|记录|统计|采集|量化)(?:一下|下)?(?:现在|当前)?";
        const string metric = "(.*?(?:耗时|延迟|吞吐量|帧率|内存占用|CPU 占用|(?:启动|加载|执行|响应|运行)时间).*)";
        var measured = Tasks.Select(task => task.Rewrite((measure + metric, "$1"))).ToArray();
        var requestedMetrics = measured.OfType<string>().ToArray();
        if (requestedMetrics.Length != 1)
            return null;
        string requested = requestedMetrics[0];
        if (Tasks.Count == 1)
            return $"实测并记录当前{requested}";

        var observations = Tasks.Where((_, index) => measured[index] is null).ToArray();
        const string symptom = "(?:现在|目前)?(.+?)(?:有点|很|太)?(?:卡顿|卡|响应慢|慢)(?:了|明显)?";
        if (observations.Length != 1 || observations[0].Rewrite((symptom, "$1")) is not { } affected)
            return null;

        string target = requested.Matches("^(?:耗时|延迟|吞吐量|帧率|内存占用|CPU 占用)$") ? affected + requested : requested;
        return $"实测并记录当前{target}";
    }

    internal (string Goal, string Check)? GoalOutcome()
    {
        if (Tasks.Count == 0)
            return null;
        string first = Tasks[0];
        const string assess = "(?:这次|现在)?(?:要|想|先|麻烦)?(?:看一看|看看|看一下|看下|确认|判断|评估|核实)";
        var goal = first.Rewrite(
            (assess + "(.+?)够不够", "判断$1是否满足需求"),
            (assess + "(.+?)能不能接受", "评估$1是否可以接受"),
            (assess + "(.+?)合不合适", "判断$1是否合适"),
            (assess + "(.+?)是否(.+)", "依据现有资料核对$1是否$2"));
        if (goal is not null)
        {
            if (Tasks.Count == 1)
                return (goal, "给出明确结论和判断依据；信息不足时，指出还缺哪项关键信息。");
            if (Tasks.Count == 2 && Tasks[1].Rewrite(("(?:最后|最终|完成后)(?:请)?(?:用|给出?|输出|写|回答|说)(?:我)?([^，。]{0,16}结论)", "$1")) is { } deliverable)
            {
                string format = deliverable.Rewrite(("一句(?:话)?(.+)", "用一句话给出$1")) ?? "给出" + deliverable;
                return (goal, $"依据现有信息{format}；如果证据不足，明确说暂无法判断。");
            }
            return null;
        }

        if (Tasks.Count != 1)
            return null;

        (string Names, string Check)[] formats =
        [
            ("核对清单|任务清单|清单|待办表", "每项写清要做什么、怎样算完成。已知的负责人和截止时间照录。"),
            ("对照表|表格", "每行对应一条原始信息，同类内容用一致的列名，缺失值明确标出。"),
            ("提纲|大纲", "逐项写清每一部分要讲什么，以及它如何服务于主题。"),
            ("操作说明|使用说明|说明文档", "按实际操作顺序列步骤，并写清看到什么结果表示操作成功。")
        ];
        const string action = """(?:准备|制定|制作|列出|整理|列|做|写|生成)(?:一?(?:份|个|张|套))?\s*""";
        foreach (var (names, check) in formats)
        {
            string artifact = "(" + names + ")";
            string subject = """((?!(?:一?[份个张套]|这个|那个|它)\s*(?:""" + names + """)$).{2,}?)(?:的)?\s*""";
            goal = first.Rewrite(
                ("""(?:把|将)(.+?)(?:整理|归纳|汇总|做)(?:成|为)(?:一?(?:份|个|张|套))?\s*""" + artifact, "以$1为内容，交付$2"),
                ("(?:给|为)(.+?)" + action + artifact, "围绕$1交付$2"),
                (action + subject + artifact, "围绕$1交付$2"));
            if (goal is not null)
                return (goal, check);
        }
        return null;
    }

    internal (string Goal, bool Open)? MediaCut()
    {
        const string duration = """([0-9零〇一二两三四五六七八九十百千半]+(?:[.．][0-9]+)?\s*(?:小时|分钟|秒|分)(?:\s*[0-9零〇一二两三四五六七八九十百半]+\s*(?:分钟|秒))?(?:左右|以内|以下|之内|内)?|[0-9]{1,2}[:：][0-9]{2})""";
        const string cap = """(?:(?:剪辑|剪短|剪|裁剪|裁短|缩短|缩减|压缩|压短|压|裁)(?:到|至|成|为)|控制在|限制在)\s*""";
        const string media = """(?:把|将|让)?\s*(.+?)(?:的?(?:时长|片长))?""";
        const string target = cap + duration + "(?:的?(?:短片|版本|成片|视频))?";
        (string, string)[] precise =
        [
            (media + target, "将$1的时长控制在$2"),
            (media + """(?:剪短|缩短|裁短|缩减|减少|删减)\s*""" + duration, "从$1中剪去$2的内容"),
            (media + """(?:剪掉|剪去|裁掉|截掉)\s*""" + duration, "从$1剪除$2"),
            ("(?:把|将)?(.+?)(?:剪掉|剪去|裁掉|截掉|删掉|去掉)", "剪除$1"),
            ("(?:剪掉|剪去|裁掉|截掉|删掉|去掉)(.+)", "剪除$1")
        ];
        (string, string)[] flexible =
        [
            (media + "(?:剪短|裁短|压短|缩短|剪得更?短|剪得更?紧凑|剪紧凑)(?:一点儿?|点儿?|一些|一截|一下|些)?", "$1"),
            ("(?:缩短|压缩|精简|精剪|剪短|删减)(?:一下)?(.+?)(?:的?(?:时长|片长))?", "$1"),
            ("(.+?)(?:的?(?:时长|片长))?(?:太长了?|有点长|太拖沓了?)", "$1")
        ];

        var goals = new List<string>();
        string? openSubject = null;
        foreach (var phrase in Tasks)
        {
            string task = phrase.Replacing("^(?:请(?:你)?|先)?(?:只想看看|只想知道|先说说|告诉我)?(?:如何|该怎么|怎么|怎样)", "");
            if (task.Rewrite(precise) is { } goal)
                goals.Add(goal);
            else if (openSubject is not null && task.Rewrite((target, "$1")) is { } limit)
            {
                goals.Add($"将{openSubject}的时长控制在{limit}");
                openSubject = null;
            }
            else if (task.Rewrite(flexible) is { } subject && (openSubject is null || openSubject == subject))
                openSubject = subject;
            else if (Rephrase(task) is { } additional)
                goals.Add(additional);
            else
                return null;
        }

        if (openSubject is not null)
            goals.Insert(0, $"缩短{openSubject}的时长");
        return goals.Count == 0 ? null : (string.Join("，", goals), openSubject is not null);
    }
}
