namespace PromptMythmaker.Core;

public static class MatchingPolicy
{
    internal const string LanguagePrefix = """^用\s*(中文|英文|英语|普通话|粤语|德语|法语|日语|韩语|西班牙语|葡萄牙语|俄语|[A-Za-z]{2,24})\s*""";
    internal const string MediaAsset = "视频|短片|成片|音频|录音|播客|口播片段|镜头|片段|素材|画面|旁白";
    internal enum Intent
    {
        Reply, Briefing, Writing, Fault, Performance, MediaTrimming, MediaPacing, Interface, Evidence, Planning
    }

    internal sealed record Assessment(
        HashSet<Intent> Intents, bool Literal, bool Direct, bool Advisory,
        bool NoChanges, bool MeasurementOnly, bool Simplify);

    private sealed class Signals
    {
        private readonly string task;
        private readonly string first;
        private readonly string context;

        internal Signals(IEnumerable<string> tasks, IEnumerable<string> limits)
        {
            const string payload = """“[^”]*”|「[^」]*」|『[^』]*』|‘[^’]*’|\"[^\"]*\"|`[^`]*`""";
            string[] phrases = tasks.Select(task => RewritePolicy.StripSpeech(task).Replacing(payload, "〈素材〉")).ToArray();
            task = string.Join("，", phrases);
            first = (phrases.FirstOrDefault() ?? "")
                .Replacing("^(?:可以帮我|能帮我|我(?:们)?(?:需要|准备|打算|计划|要|得))", "")
                .Replacing(LanguagePrefix, "");
            context = string.Join("，", phrases.Concat(limits));
        }

        internal bool Has(string pattern) => task.Matches(pattern);
        internal bool Starts(string pattern) => first.Matches("^(?:" + pattern + ")");
        internal bool Scope(string pattern) => context.Matches(pattern);
        internal bool EvidenceAction =>
            Starts("从.{1,20}出发|(?:请|先|只|仅)?(?:分析|调研|研究|调查|对比|比较|整理资料|找资料|总结|复盘|核实|核对|解释|审查|评估)");

        internal bool ConcreteEdit =>
            Starts("""(?:把|将).{1,35}(?:的颜色|颜色)?(?:改为|改成|换成|设为|设置为|调成)(?:.{1,6}色|#[A-Fa-f0-9]{3,8})|(?:把|将).{0,35}(?:标题|名称|文件名|文案|文稿|文字|提示语|标签|字段名)(?:改为|改成|换成|设为|设置为).+|(?:把|将).{1,35}(?:改名为|重命名为|移到|移至|挪到)""");

        internal bool Drafting
        {
            get
            {
                const string action = """(?:写|拟|起草|撰写|润色|改写|拟定|重写|制作|准备(?!降低|缩短|加快|优化|改善|修复|解决|排查|检查|测量|测试)|生成|设计|做)""";
                return Starts("(?:请|先|直接|根据.{1,26}?)?" + action)
                    && !Starts(action + """.{1,24}(?:的时候|过程中|后|时)(?:就|总|会|容易|出现|很|变|有点|太)*?(?:慢|卡|崩溃|闪退|报错)""");
            }
        }

        internal bool Incident =>
            Has("""闪退|崩溃|崩了|报错|卡死|死机|黑屏|白屏|(?:突然|意外|异常)退出|打不开|无响应|没反应|bug\b|crash|exception|报了错|程序出错|修复.{0,12}(?:问题|错误|故障)|故障|错误码""");

        internal bool Technical =>
            Has("""程序|代码|运行|脚本|接口|延迟|性能|加载|算法|编译|数据库|渲染|函数|执行时间|软件|系统|应用|app\b|sql|python|服务|页面|网站|网页|启动|响应|查询|导出|批处理|faster|speed up""");

        internal bool Speed =>
            Has("""加快|加速|提速|速度|变快|快(?:一?点|一?些)|更快|能快多少|最快能|快.{0,6}倍|慢|耗时|性能|延迟|卡顿|(?:运行|执行|加载|启动|响应)时间|faster|speed up|(?:降到|缩短到)\s*[0-9]+\s*(ms|毫秒|秒)""")
                || (Technical && Has("""有点卡|很卡|太卡|卡得|卡了|卡\s*$"""));

        internal bool MediaPacing =>
            Speed && Has("动画|视频|播放|语速|音频|镜头|节奏|配音|旁白|转场")
                && !Has("导出|导入|渲染|编码|播放.{0,6}(?:卡|掉帧|延迟)|延迟|渲染耗时|加载|卡顿|程序|编译|脚本|运行");

        internal bool MediaTrimming
        {
            get
            {
                if (Has("剪短|剪得.{0,3}短|剪紧凑|剪(?:辑)?(?:到|至|成)|压短|裁短|剪掉|剪去|裁掉|截掉|精剪") &&
                    Has(MediaAsset + "|口播|采访|开头|结尾|片头|片尾|秒|分钟"))
                    return true;

                if (!Has(MediaAsset) || Has("(?:视频|口播|录音|旁白).{0,3}(?:文案|脚本|字幕稿)"))
                    return false;

                return Has("缩短|压缩.{0,5}时长|精简|删减|太长了?|有点长|(?:时长|片长).{0,6}(?:控制|缩到|压到|压缩|缩短)")
                    && !Has("(?:导出|导入|转码|渲染|编码|加载).{0,4}(?:时间|耗时|时长|速度)|文件(?:大小|体积)");
            }
        }
    }

    private sealed record Rule(Intent Intent, Func<Signals, bool> Detects, string Guide);

    // The same catalog provides the local candidates and the model's routing guidance.
    private static readonly Rule[] Rules =
    [
        new(Intent.Reply, signal =>
            signal.Starts("""(?:给|向).{1,28}(?:回|回复|回覆|答复)|(?:先|直接|(?:我)?(?:该|要)?(?:怎么|如何))?(?:回复|回覆|答复|回应|回|回信)(?:.{0,26}(?:邮件|来信|信件|私信|消息|留言|评论|短信|微信|客户|对方|收件人|同事|领导|用户|甲方|乙方|他|她))|(?:这封|这条|这个|对方的).{1,24}(?:怎么|如何|该不该|要不要|该怎么)(?:回|答复)""")
                || (signal.Has("来信|邮件|私信|消息|留言|评论|短信|微信") && signal.Has("(?:怎么|如何|该怎么)(?:回|答复)")),
            "需要回复邮件、消息、评论或其他现成沟通材料，而回复目的隐含时，用 restate，让执行者先用自己的话复述希望对方知道什么、做什么。缺原文时先索取，确认后起草。目的明确或明确要求直接起草时按原要求写。"),
        new(Intent.Briefing, signal =>
            (signal.Drafting || signal.Starts("(?:给|为|面向).{1,24}(?:写|做|准备|制作|拟|列|汇报|展示|设计)|(?:列|出|策划|筹备)"))
                && signal.Has("""PPT(?![A-Za-z0-9_])|幻灯片|演示文稿|汇报|复盘汇报|提案|路演|演讲|分享会|宣讲"""),
            "制作汇报、演示、路演或提案。已经知道交付物，但受众、主题或期望决定不明时，用 interview，让执行者一次只问一个仍缺的问题，再按回答列提纲。已知字段直接沿用。"),
        new(Intent.Writing, signal =>
            !signal.EvidenceAction && !signal.MediaPacing && !signal.MediaTrimming && signal.Has("""文案|推文|文章|小红书|邮件|发言稿|演讲稿|口播|朋友圈|广告语|润色|改写|写.{0,18}(?:信|诗|故事|通知|介绍|总结|标题|简介|报告|教程)"""),
            "撰稿或改稿。需要删减才用 subtract。明确是成稿且依赖给定事实才用 raw。语气、篇幅和逐字保留的素材属于硬限制；交付已经明确时尽量简短。"),
        new(Intent.Fault, signal =>
            signal.Incident && !signal.Drafting && !signal.ConcreteEdit,
            "排查软件异常。明确只诊断时用 repro 或 sharpen，遵守日志、复现、代码改动等范围。开放的反复异常退出可用 wishPrevent 加 rootCause，把目标推进到消除同一根因及验证防复发。"),
        new(Intent.MediaTrimming, signal =>
            signal.MediaTrimming && !signal.Drafting && !signal.ConcreteEdit,
            "缩短视频或音频的成片时长、剪掉特定片段或精简素材。给了目标时长、缩短多少或删除范围就保留；目标开放时，可用 subtract，优先去掉空白和重复，保留关键信息，按需确认目标时长。保持原有播放速度，除非用户要求变速。"),
        new(Intent.MediaPacing, signal =>
            signal.MediaPacing && !signal.MediaTrimming && !signal.Drafting,
            "内容的播放速度、动画节奏或语速属于创作调整。需要时用 prove 实际试播；出现卡顿、导出慢、加载慢等实际性能症状时按软件性能判断。"),
        new(Intent.Performance, signal =>
            signal.Speed && !signal.MediaPacing && !signal.MediaTrimming && !signal.Drafting && !signal.ConcreteEdit
                && (signal.Technical || signal.Starts("(?:请)?(?:把?(?:这个|它)?再?)?(?:加快|加速|提速|变快|快(?:一点|些|一下))")
                    || signal.Has("提速|卡顿|能快多少|加快到|加快.{0,7}倍|加速.{0,7}倍"))
                && !signal.Scope("""(?:不要|别|不用|无需|不是要|不需要)(?:再|进行)?(?:加速|提速|加快|优化性能)(?:[，,。 ]|$)"""),
            "软件操作慢或需要提速。benchmark 要求测量用户感知的完整步骤。开放且目标模糊时，可用 ambition 给出 100 倍挑战；指定指标、小改或仅测量时照做，实测决定结果。"),
        new(Intent.Interface, signal =>
            !signal.EvidenceAction && signal.Has("""界面|页面|页(?=做得|做的|做成|改得|改成|优化|看起来)|这页|该页|排版|版式|视觉|布局|按钮|字体|配色|高级感|高级一点|更高级|好看一点|太丑|动效|ui\b|网页|交互"""),
            "设计与体验。主观感受可用 reframe 写成视觉层级、留白、对比度或反馈等可检查的改变；减少干扰时用 subtract。明确指定的颜色、位置或文案直接改写。"),
        new(Intent.Evidence, signal =>
            signal.EvidenceAction || (!signal.Technical && signal.Has("数据|报告|证据|对比|比较|分析|总结|复盘") && !signal.Drafting),
            "调研、比较、核对或复盘。用 raw 把判断落到原始材料，用 sharpen 区分已知事实和待验证的判断。保留时间、口径、指标、排除项和禁止推断的要求。"),
        new(Intent.Planning, signal =>
            signal.Starts("""(?:先|直接|帮我)?(?:规划|策划|安排|制定|制订|设计|做|给|为|写|起草|准备|弄|列|想|组织|筹备).{0,32}(?:方案|计划|行程|路线|课程|培训|活动|工作坊|旅行|学习|项目|会议|发布会|研讨会|聚会)""")
                || signal.Starts("规划|策划|筹备")
                || (signal.Has("计划|培训|活动|工作坊|旅行|学习|项目|会议|发布会|研讨会|聚会") && signal.Has("(?:^|[，,])(?:帮我|先)?(?:规划|策划|安排|筹备)")),
            "未定方向的计划、培训、活动与方案。交付物明确但受众、目的或关键限制未给时可用 interview 逐项补齐；预算、时长、对象和目标已给时沿用，避免重复询问。")
    ];

    internal static Assessment Assess(IEnumerable<string> tasks, IEnumerable<string> limits, string? source = null)
    {
        var signals = new Signals(tasks, limits);
        const string destination = "(?:翻译成|译成|翻成|翻译为)";
        bool styleRequest = signals.Has(destination + "[^，。]{0,40}(?:样式|风格|口吻|写法|表达方式|提示词|自己的话|人话)");
        bool translation = !styleRequest && (signals.Starts("(?:翻译(?!器|规则|功能|系统|质量|流程|模式|方法)|译成|翻成)")
            || signals.Has(destination));
        var literal = signals.Starts("(?:只做转写|只整理口述|原样输出|一字不改|只改错别字|逐字翻译)") || translation
            || signals.Scope("不要扩写|别扩写|不要补充|不要加任何");
        var direct = signals.ConcreteEdit
            || signals.Scope("""直接(?:写|回复|答复|出稿|输出|给|列|做|制作|起草)|先(?:给|列|输出|返回)(?:正文|草稿|成稿|回信|回复|大纲|PPT)|(?:别|不要|不用|不必|无需|不)(?:再)?(?:提问|追问|问我|问问题|确认|采访)|(?:只|仅)(?:要|给|输出|返回)(?:正文|成稿|回信|回复|大纲|PPT)""");
        var noChanges = signals.Scope("""(?:不要|不能|禁止|不许|不需要|无需|不用|别|不准|暂不|先不|不做)(?!大改|大幅)[^，,。]{0,4}(?:修复?|动|改动?|修改|优化|实现|执行|写代码|跑|操作|调整)(?=[^，,。]{0,4}(?:代码|源码|文件|闪退|故障|问题|bug)|(?:程序|了)?\s*(?:[，,。！!？?]|$))|不(?:改动?|修改|碰|动)(?:任何)?(?:代码|源码|文件)|保持(?:现有|当前)?代码不变|(?:只|仅)(?:读|查看)代码""");
        var firstReadOnly = signals.Scope("""(?:^|[，,])(?:请|你)?(?:先|暂时|暂且)(?:只)?(?:排查|检查|分析|复现|看一下|看看|测量|测试|测一下)""")
            && !signals.Has("再(?:做|进行)?(?:最小)?(?:修复?|改|解决|优化|动手|提速|加快)");
        var measurementOnly = signals.Has("""(?:^|[，,])(?:请|先|只|仅|直接)*(?:实测|记录|测量|测算|测试|测一下|测一测|统计)[^，,]{0,30}(?:耗时|延迟|用时|时长|帧率|响应速度|运行时间|启动时间|加载时间)""")
            && !signals.Has("(?:再|随后|并)(?:改|优化|提速|加快)|(?:^|[，,])(?:再|还要|帮我)?(?:优化|提速|加快)");
        var advisory = noChanges || firstReadOnly || measurementOnly
            || signals.Scope("讨论|聊聊|思路|可行性|先评估|给.{0,4}建议|(?:只|仅).{0,2}(?:评估|分析|检查|排查|定位|复现|看(?:看|日志)|读代码|解释|说说|给方案|测量|测试)|怎么做|怎么办|怎么修|怎么剪|怎样剪|如何|为什么|什么原因|能不能|会不会|可不可以|能快多少|最快能")
            || (source is { Length: > 0 } && source[^1] is ('?' or '？') && signals.Starts("什么|哪|怎么|是否|能否"));
        return new Assessment(Rules.Where(rule => rule.Detects(signals)).Select(rule => rule.Intent).ToHashSet(),
            literal, direct, advisory, noChanges, measurementOnly, signals.Scope("精简|简化|去掉|删[除掉减]|做减法|更简洁|简单点|太复杂|太多了|(?:太|有点|很)(?:拥)?挤"));
    }

    private const string Priority = """
        先识别主要动作、对象、希望得到的结果和显式约束。题材中提到的名词、引文和否定的操作不是任务意图。明确限制和最后一次改口优先；多项任务按实际关系保留。只在一种方法确实能改变目标、写法或验收时引用，首句先给最有用的指令。
        找不到更具体的原则时，可用 goalOutcome。围绕原话有依据的目标、需要交付的结果和如何确认完成，只补足确实有用的部分。具体指标、格式与事实缺失时不猜测。简单问候、没有明确任务的文字，或已经写得清楚且无实质可补的输入，直接返回原文，引用留空。明确要处理但缺关键动作时，可以只问一个问题；已能写成有用提示词时，把必要的确认交给执行者。
        """;

    public static string Guidance { get; } = string.Join("\n", Rules.Select(rule => rule.Guide).Prepend(Priority));
}
