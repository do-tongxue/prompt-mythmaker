using System.Text;
using System.Text.Json;
using PromptMythmaker.App;
using PromptMythmaker.Core;

foreach (var request in new[] { "帮我设计一个logo", "我想做一个记账软件", "帮我做一个旅行攻略" })
{
    var result = OfflineTranslator.Translate(request);
    Require(result.Disposition == Disposition.Rewritten && result.IsValidFor(request), request);
}
(string Request, string[] Phrases)[] multi = [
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
Console.WriteLine($"Mac 0.5.2 parity: {fixture.RootElement.GetArrayLength()} inputs verified.");

const string response = """
    {"disposition":"rewritten","title":"核对报告数字","body":"逐项核对报告里的每个数字并标注来源。","references":[{"id":"raw","excerpt":"标注来源","application":"让数字能追溯。"}]}
    """;
var decoded = CodexTranslator.Decode(response, "核对报告里的数字来源");
Require(decoded.Disposition == Disposition.Rewritten && decoded.ReferenceIds.SequenceEqual(["raw"]), "Valid model response was rejected.");
Require(decoded.ReferenceApplications?["raw"] == "「标注来源」\n让数字能追溯。", "Reference application was misformatted.");
RequireThrows<InvalidOperationException>(() => CodexTranslator.Decode(response.Replace("\"raw\"", "\"bad\""), "核对报告"));
RequireThrows<InvalidOperationException>(() => CodexTranslator.Decode(response.Replace("\"excerpt\":\"标注来源\"", "\"excerpt\":\"正文没有这句话\""), "核对报告"));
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
