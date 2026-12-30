namespace PromptMythmaker.Core;

public sealed record Reference(
    string Id,
    string Idea,
    string Source,
    string Quote,
    string Application,
    string Address,
    string Matches)
{
    public string Name => Idea;
    public string Description => Matches;
}

public static class ReferenceLibrary
{
    private const string Repo = "https://github.com/lgs/lauren-plugins/blob/main/pstack/";
    private const string Wish = "https://x.com/poteto/status/2126754224843473374";

    public static IReadOnlyList<Reference> All { get; } =
    [
        new("goalOutcome", "先说清目标与可验收的结果", "pstack · The pstack guide",
            "Give the agent a goal and a way to check it",
            "围绕已有目标说明要交付什么，以及怎么核对完成。只补缺的部分。",
            Repo + "docs/guide/README.md#if-you-only-remember-one-thing",
            "任务可辨且没有更具体的原则，或者交付物已有方向但完成标准不明。问候和完整要求可以原样返回。"),
        new("ambition", "许愿式编程 · 放大目标", "Lauren Tan · Delusional Prompts",
            "make this 100x faster",
            "把「快一点」改成针对用户实际卡顿步骤的 100 倍挑战，鼓励从算法、数据流或重复工作里找数量级的收益。",
            Wish,
            "目标开放的性能优化。用户给了固定目标、范围或明确只想小改时，保留原限度。"),
        new("benchmark", "Explain the Number · 实测提速", "pstack · Verify and ship",
            "Does it reproduce over alternating runs, with a median and a range?",
            "把「快一点」落到可比较的耗时上。同一条件多跑几次，用中位数和波动范围判断是否真的变快。",
            Repo + "docs/guide/06-verify-and-ship.md#vet-a-measured-number-with-benchmark-checklist",
            "需要衡量用户实际感受到的性能，或验证提速幅度。匹配真实操作以及对应的前后基线。"),
        new("wishPrevent", "许愿式编程 · 防止同类故障复发", "Lauren Tan · Delusional Prompts",
            "turn every bug we've ever fixed into a property test",
            "把一次闪退升级为防止同一类故障复发，并把触发条件写进可重复运行的回归检查。",
            Wish,
            "开放的闪退、崩溃或防复发需求。明确只检查、不改动或要求最小修复时，按指定范围处理。"),
        new("rootCause", "Fix Root Causes · 找到共同根因", "pstack · Fix Root Causes",
            "Trace each symptom back to the first place the system went wrong",
            "查清异常状态最早在哪里产生，以及还有哪些操作会进入同一状态。",
            "https://github.com/cursor/plugins/blob/main/pstack/skills/principle-fix-root-causes/SKILL.md",
            "闪退、错误或其他故障。适合把单个症状追溯到具体触发条件或共同根因。"),
        new("prove", "直接验证结果", "pstack · Prove It Works",
            "Verify every task output by checking the real thing directly.",
            "要求在实际使用路径上核对输出，让改动有没有达到目的可以直接检查。",
            "https://github.com/cursor/plugins/blob/main/pstack/skills/principle-prove-it-works/SKILL.md",
            "验收条件不明确且可通过真实产物或操作验证的任务。具体的小改动通常直接写即可。"),
        new("sharpen", "让判断有依据", "pstack · Sharpen",
            "Say what, other than you or me, would show the result is right.",
            "补上能独立核实的判断依据，并说清哪些结论还有待验证。",
            Repo + "skills/sharpen/SKILL.md",
            "排查、评估或分析结论依赖证据，且用户尚未说明如何核实。"),
        new("restate", "先对齐目的", "pstack · In Your Own Words",
            "Restate in your own words what you think the user's goals are and what problem they're trying to solve.",
            "先复述真正想解决的问题。发现关键歧义时，只追问会影响结果的部分。",
            Repo + "skills/in-your-own-words/SKILL.md",
            "有现成的邮件、讨论或需求可读，但目标或希望对方采取的行动还不明确。可先复述理解，确认后再起草。"),
        new("interview", "反向采访 · 一次只问一个问题", "Lauren Tan · 用 Grok Bot 自动化任何事",
            "Ask one question at a time",
            "让 AI 逐个问清受众和希望达成的结果，再据此组织交付物。",
            "https://poteto.fyi/en/articles/automate-anything-with-grok-bot/",
            "只说了要做汇报、PPT 或提案，但缺少受众、主题或想达成的行动。已给出的信息直接沿用。"),
        new("reframe", "把感觉说具体", "词汇即能力",
            "learn new words. you can only ask for what you can imagine",
            "把「高级一点」之类的感受拆成能看见的差别，例如阅读顺序、视觉对比与操作反馈。",
            "https://x.com/poteto/status/2128224903812006072",
            "用户能感受到好坏，但缺少能描述具体变化的领域术语。"),
        new("repro", "先复现故障", "pstack · User Guide",
            "repro first, then fix and verify.",
            "先找出触发问题的最短路径。只有在要求修复时，才继续改动并用同一路径验证。",
            Repo + "docs/guide/README.md",
            "故障排查需要有可重复的触发步骤。保留用户对修复或诊断范围的要求。"),
        new("subtract", "保住关键，删去多余", "让提示词「稍微妄想一点」",
            "delete half the codebase without breaking anything",
            "先确定必须保留的内容，再删掉重复和干扰。",
            Wish,
            "明确要精简文字、代码、界面或媒体内容，且需要先界定必须保留的内容或功能。"),
        new("raw", "回到原始材料", "pstack · Sharpen",
            "Name the rawest material they would start from",
            "让事实、数字和判断可以追溯到一手材料，缺少证据的细节留空或明确说明。",
            Repo + "skills/sharpen/SKILL.md",
            "整理材料、对比或写作任务涉及可查证的事实和数字。")
    ];

    private static readonly Dictionary<string, Reference> ById = All.ToDictionary(item => item.Id);
    public static IReadOnlyList<string> Ids { get; } = All.Select(item => item.Id).ToArray();

    private static string Resource(string name)
    {
        using var stream = typeof(ReferenceLibrary).Assembly.GetManifestResourceStream(name);
        if (stream is null) return "";
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }

    public static string Guidance { get; } = Resource("OnlineGuide.txt");
    public static IReadOnlyList<Reference> Methods { get; } =
        System.Text.Json.JsonSerializer.Deserialize<Reference[]>(Resource("Methods.json"),
            new System.Text.Json.JsonSerializerOptions { PropertyNameCaseInsensitive = true }) ?? [];

    public static IReadOnlyList<Reference> Get(IEnumerable<string> ids, bool fromAgent = false) =>
        ids.Select(id => (!fromAgent ? ById.GetValueOrDefault(id) : null)
            ?? Methods.FirstOrDefault(item => item.Id == id)).OfType<Reference>().ToArray();
}
