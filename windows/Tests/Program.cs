using System.Text;
using System.Text.Json;
using PromptMythmaker.App;
using PromptMythmaker.Core;

var setup = CodexTranslator.SetupPrompt();
Require(setup.Contains(@"%LOCALAPPDATA%\PixelPotato\agent.json") && setup.Contains("standard") &&
    setup.Contains("不发起真实联网翻译"), "Missing connection instructions.");
using (var example = JsonDocument.Parse(setup.Split('\n').Single(line => line.StartsWith('{'))))
{
    Require(example.RootElement.GetProperty("kind").GetString() == "codex" &&
        example.RootElement.GetProperty("arguments").GetArrayLength() == 0, "Invalid setup example.");
}
Console.WriteLine("Embedded setup instructions verified.");

foreach (var request in new[] { "帮我设计一个logo", "我想做一个记账软件", "帮我做一个旅行攻略" })
{
    var result = OfflineTranslator.Translate(request);
    Require(result.Disposition == Disposition.Rewritten && result.IsValidFor(request), request);
}
(string Request, string[] Phrases)[] multi = [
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
];
foreach (var (request, phrases) in multi)
{
    var result = OfflineTranslator.Translate(request);
    Require(result.Disposition == Disposition.Rewritten && result.IsValidFor(request) &&
        phrases.All(word => result.Body.Contains(word)), request + " -> " + result.Body);
}
var report = "bug 修复\n请检查一下第一版的翻译器，有用户反馈发什么返回什么，检查下是什么问题？";
var bug = OfflineTranslator.Translate(report);
Require(bug.Disposition == Disposition.Rewritten && bug.IsValidFor(report) &&
    new[] { "第一版的翻译器", "输出都与原文相同", "复现", "修复根因", "回归测试" }.All(word => bug.Body.Contains(word)), report);
var spokenCases = JsonSerializer.Deserialize<string[][]>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "SpokenCases.json")))!;
foreach (var row in spokenCases)
{
    var result = OfflineTranslator.Translate(row[0]);
    Require(result.Disposition == Disposition.Rewritten && result.IsValidFor(row[0])
        && row.Skip(1).All(word => result.Body.Contains(word)), row[0] + " → " + result.Body);
}
Console.WriteLine($"Spoken requests passed: {spokenCases.Length}");
var fixturePath = Path.Combine(AppContext.BaseDirectory, "MacBaseline.json");
using var fixture = JsonDocument.Parse(File.ReadAllText(fixturePath));
var errors = new List<string>();
foreach (var row in fixture.RootElement.EnumerateArray())
{
    var input = row.GetProperty("input").GetString()!;
    var expected = row.GetProperty("expected");
    var result = OfflineTranslator.Translate(input);
    var expectedIds = expected.GetProperty("referenceIDs").EnumerateArray()
        .Select(reference => reference.GetString()!).ToArray();
    var expectedApplications = expected.TryGetProperty("referenceApplications", out var applications)
        ? applications.EnumerateObject().ToDictionary(item => item.Name, item => item.Value.GetString()!)
        : new Dictionary<string, string>();
    var actualApplications = result.ReferenceApplications ?? new Dictionary<string, string>();
    var expectedDisposition = expected.GetProperty("disposition").GetString()!;
    if (string.IsNullOrWhiteSpace(input)) expectedDisposition = "unavailable";

    if (result.Title != expected.GetProperty("title").GetString() ||
        result.Body != expected.GetProperty("body").GetString() ||
        !string.Equals(result.Disposition.ToString(), expectedDisposition, StringComparison.OrdinalIgnoreCase) ||
        !result.ReferenceIds.SequenceEqual(expectedIds) ||
        actualApplications.Count != expectedApplications.Count ||
        expectedApplications.Any(item => !actualApplications.TryGetValue(item.Key, out var value) || value != item.Value))
    {
        errors.Add($"{input}\n  Mac: {expected.GetProperty("body").GetString()} [{string.Join(", ", expectedIds)}]\n" +
                   $"  Win: {result.Body} [{string.Join(", ", result.ReferenceIds)}]");
    }
}
Require(errors.Count == 0, $"{errors.Count} Mac parity failures:\n{string.Join("\n", errors)}");
Require(ReferenceLibrary.All.Select(reference => reference.Id).Distinct().Count() == 13, "Expected 13 unique methods.");
Console.WriteLine($"Mac parity: {fixture.RootElement.GetArrayLength()} inputs verified.");

Require(ReferenceLibrary.Methods.Select(r => r.Id).Distinct().Count() == 33 &&
    ReferenceLibrary.Methods.All(r => ReferenceLibrary.Guidance.Contains("\n" + r.Id + "｜") &&
        r.Address.StartsWith("https://") && r.Quote.Length > 0), "Check method IDs and sources.");
Require(ReferenceLibrary.Guidance.Contains("不要先重复"), "Missing online guidance.");
const string protectedText = "不要改写，只帮我标出有歧义的句子";
Require(!RewritePolicy.IsGreeting(protectedText) && !RewritePolicy.IsGreeting("你好，帮我写封邮件。"), "Task skipped.");
var edited = CodexTranslator.Decode("""
    {"disposition":"rewritten","body":"不要改写，只帮我标出有歧义的句子，并列出每种可能的理解。","references":[null,{"id":"bad"},{"id":"raw","excerpt":"不存在","application":"无关"},{"id":"contrast","excerpt":"每种可能的理解","application":"对照不同读法"},{"id":"contrast","excerpt":"理解","application":"重复"}]}
    """, protectedText);
Require(edited.IsValidFor(protectedText) && edited.ReferenceIds.SequenceEqual(["contrast"]) &&
    edited.Prompt == protectedText + "，并列出每种可能的理解。", "A valid prompt must remain copyable.");
var question = CodexTranslator.Decode("""{"disposition":"clarification","body":"需要交付哪种文件"}""", protectedText);
Require(question.Disposition == Disposition.Clarification && question.IsValidFor(protectedText), "Question lost.");
Require(OfflineTranslator.Translate("每回切换账号就崩溃，彻底解决").Body.Contains("「切换账号」"), "Lost trigger.");
Require(OfflineTranslator.Translate("最近的差评多了起来").ReferenceIds.SequenceEqual(["raw"]), "Missing offline source.");

const string response = """
    {"disposition":"rewritten","title":"核对报告数字","body":"逐项核对报告里的每个数字并标注来源。","references":[{"id":"raw","excerpt":"标注来源","application":"让数字能追溯。"}]}
    """;
var decoded = CodexTranslator.Decode(response, "核对报告里的数字来源");
Require(decoded.Disposition == Disposition.Rewritten && decoded.ReferenceIds.SequenceEqual(["raw"]), "Valid model response was rejected.");
Require(decoded.ReferenceApplications?["raw"] == "「标注来源」\n让数字能追溯。", "Reference application was misformatted.");
Require(CodexTranslator.Decode(response.Replace("\"raw\"", "\"bad\""), "核对报告").ReferenceIds.Count == 0,
    "Unknown citations should not replace the body.");
Require(CodexTranslator.Decode(response.Replace("\"excerpt\":\"标注来源\"", "\"excerpt\":\"正文没有这句话\""), "核对报告").Prompt == decoded.Prompt,
    "An unmatched excerpt must not erase a valid body.");
RequireThrows<InvalidOperationException>(() => CodexTranslator.Decode("{\"disposition\":\"rewritten\"}", "核对报告"));

const string unchanged = """{"disposition":"unchanged","title":"","body":"","references":[]}""";
var original = "  原样返回一些内容。  ";
Require(CodexTranslator.Decode(unchanged, original).Prompt == original, "Model unchanged response lost original input.");
Require((await CodexTranslator.TranslateAsync("早上好", CancellationToken.None)).Prompt == "早上好",
    "Greeting should skip CLI launch.");

if (OperatingSystem.IsMacOS() || OperatingSystem.IsLinux())
{
    var directory = Directory.CreateTempSubdirectory("prompt-mock-");
    try
    {
        var mock = Path.Combine(directory.FullName, "mock-codex");
        File.WriteAllText(mock, """
            #!/bin/sh
            while [ "$#" -gt 0 ]; do
              if [ "$1" = --output-last-message ]; then response="$2"; shift; fi
              shift
            done
            payload=$(cat)
            case "$payload" in
              *timeout*) sleep 15; exit ;;
              *fail*) exit 1 ;;
            esac
            [ "$payload" = '{"input":"mock test"}' ] || exit 2
            printf '%s' '{"disposition":"unchanged","title":"","body":"","references":[]}' > "$response"
            """.ReplaceLineEndings("\n"), new UTF8Encoding(false));
        File.SetUnixFileMode(mock, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        Require(CodexTranslator.Timeout == TimeSpan.FromSeconds(90), "Online time limit changed.");
        var profile = Path.Combine(directory.FullName, "agent.json");
        Require(CodexTranslator.Installed(profile, () => null) is null, "Missing CLI must stay offline.");
        Require(CodexTranslator.Installed(profile, () => mock)?.Kind == "codex", "Expected automatic detection.");
        File.WriteAllText(profile, "{}");
        Require(CodexTranslator.Installed(profile, () => mock) is null, "Invalid profile must not switch provider.");
        var standard = Path.Combine(directory.FullName, "mock-text");
        File.WriteAllText(standard, """
            #!/bin/sh
            [ "$#" = 1 ] && [ "$1" = "fixed value" ] || exit 2
            payload=$(cat)
            [ "$(printf '%s' "$payload" | tail -n 1)" = '{"input":"mock test"}' ] || exit 3
            printf '%s' '逐项核对报告里的每个数字并标注来源。'
            """.ReplaceLineEndings("\n"), new UTF8Encoding(false));
        File.SetUnixFileMode(standard, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        File.WriteAllText(profile, JsonSerializer.Serialize(new {kind="standard",path=standard,arguments=new[]{"fixed value"}}));
        var connection = CodexTranslator.Installed(profile, () => mock);
        Require(connection?.Path == standard, "Use the installed Agent.");
        var plain = await CodexTranslator.TranslateAsync("mock test", CancellationToken.None, connection!);
        Require(plain.Prompt == "逐项核对报告里的每个数字并标注来源。", "Expected plain output.");
        Console.WriteLine("Preset CLI, standard input and output, invalid profile and timeout checked.");
        var success = await CodexTranslator.RunAsync(mock, "mock test", TimeSpan.FromSeconds(3), CancellationToken.None);
        Require(success.Prompt == "mock test", "Failed to read model reply over a process boundary.");
        await RequireThrowsAsync<InvalidOperationException>(() =>
            CodexTranslator.RunAsync(mock, "fail", TimeSpan.FromSeconds(3), CancellationToken.None));
        await RequireThrowsAsync<TimeoutException>(() =>
            CodexTranslator.RunAsync(mock, "timeout", TimeSpan.FromMilliseconds(250), CancellationToken.None));
        using var stop = new CancellationTokenSource(TimeSpan.FromMilliseconds(250));
        await RequireThrowsAsync<OperationCanceledException>(() =>
            CodexTranslator.RunAsync(mock, "timeout", TimeSpan.FromSeconds(5), stop.Token));
        Console.WriteLine("Mock Codex process: UTF-8 input, output, failures, timeout and cancellation verified.");
    }
    finally
    {
        directory.Delete(recursive: true);
    }
}

Console.WriteLine("Codex response validation passed.");

static void Require(bool condition, string message)
{
    if (!condition) throw new InvalidOperationException(message);
}

static void RequireThrows<T>(Action action) where T : Exception
{
    try { action(); }
    catch (T) { return; }
    throw new InvalidOperationException($"Expected {typeof(T).Name}.");
}

static async Task RequireThrowsAsync<T>(Func<Task> action) where T : Exception
{
    try { await action(); }
    catch (T) { return; }
    throw new InvalidOperationException($"Expected {typeof(T).Name}.");
}
