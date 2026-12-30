using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace PromptMythmaker.Core;

public enum Disposition
{
    Rewritten,
    Clarification,
    Unchanged,
    Unavailable
}

public sealed class Translation(
    string title,
    string body,
    IReadOnlyList<string> referenceIds,
    IReadOnlyDictionary<string, string>? referenceApplications = null,
    Disposition disposition = Disposition.Rewritten,
    bool fromAgent = false)
{
    public bool FromAgent { get; } = fromAgent;
    public string Title { get; } = title;
    public string Body { get; } = body;
    public IReadOnlyList<string> ReferenceIds { get; } = referenceIds;
    public IReadOnlyDictionary<string, string>? ReferenceApplications { get; } = referenceApplications;
    public Disposition Disposition { get; } = disposition;
    public string Prompt => Body;
    private string? Pending { get; init; }
    internal bool HasPending => Pending != null;

    internal Translation AddingPending(List<string> items, string label = "待确认")
    {
        if (items.Count == 0) return this;
        var note = "\n\n" + label + "：" + string.Join("；", items);
        return new Translation(Title, Body + note, ReferenceIds, ReferenceApplications) { Pending = note };
    }

    public static Translation Unavailable { get; } = new("", "", [], disposition: Disposition.Unavailable);

    public static Translation Unchanged(string source) =>
        string.IsNullOrWhiteSpace(source)
            ? Unavailable
            : new("保留原句", source, [], disposition: Disposition.Unchanged);

    public bool IsValidFor(string input)
    {
        if (Disposition == Disposition.Unavailable)
            return false;

        if (Disposition == Disposition.Unchanged)
            return !string.IsNullOrWhiteSpace(Body) && Body == input &&
                   ReferenceIds.Count == 0 && (ReferenceApplications?.Count ?? 0) == 0;

        if (FromAgent)
            return !string.IsNullOrWhiteSpace(Body) && Body != input;

        if (Disposition == Disposition.Clarification &&
            (ReferenceIds.Count != 0 || Body.Length == 0 || Body[^1] is not ('？' or '?') ||
             RewritePolicy.Clauses(Body, sentencesOnly: true).Count != 1))
            return false;

        return RewritePolicy.Accepts(input, Pending is null ? Body : Body[..^Pending.Length]);
    }
}

internal static class TextRules
{
    private const RegexOptions Options = RegexOptions.CultureInvariant | RegexOptions.IgnoreCase;

    internal static bool Matches(this string text, string pattern) => Regex.IsMatch(text, pattern, Options);
    internal static string Replacing(this string text, string pattern, string replacement) =>
        Regex.Replace(text, pattern, replacement, Options);
    internal static Match Find(this string text, string pattern) => Regex.Match(text, pattern, Options);

    // Match a complete instruction and extract the slots needed to rebuild it.
    internal static string? Rewrite(this string text, params (string Pattern, string Template)[] rules)
    {
        foreach (var (pattern, template) in rules)
        {
            var match = text.Find("^(?:" + pattern + ")$");
            if (match.Success)
                return match.Result(template);
        }
        return null;
    }

    internal static int CharacterCount(this string text) => new StringInfo(text).LengthInTextElements;
}

public static class RewritePolicy
{
    private static readonly Dictionary<char, char> QuotePairs = new()
    {
        ['“'] = '”', ['「'] = '」', ['『'] = '』', ['‘'] = '’', ['"'] = '"',
        [(char)96] = (char)96, ['（'] = '）', ['('] = ')', ['《'] = '》'
    };

    private static readonly HashSet<string> Greetings =
    [
        "早上好", "上午好", "中午好", "下午好", "晚上好", "早安", "晚安", "你好", "您好",
        "嗨", "哈喽", "hello", "hi", "谢谢", "谢谢你", "多谢", "多谢啦", "辛苦了", "再见", "明天见", "收到", "好", "好的", "ok", "okay"
    ];

    // Separators inside a quotation, a code span or a grouped number belong to the payload.
    public static IReadOnlyList<string> Clauses(string text, bool sentencesOnly = false)
    {
        var ends = new Stack<char>();
        var result = new List<string>();
        var buffer = new StringBuilder();

        void Finish()
        {
            string part = buffer.ToString().Trim();
            if (part.Length != 0)
                result.Add(part);
            buffer.Clear();
        }

        for (var index = 0; index < text.Length; index++)
        {
            char current = text[index];
            if (ends.TryPeek(out char end) && current == end)
                ends.Pop();
            else if (QuotePairs.TryGetValue(current, out end))
                ends.Push(end);

            if (ends.Count == 0)
            {
                bool comma = !sentencesOnly && current is '，' or ',';
                bool groupedNumber = comma && buffer.Length != 0 && index + 1 < text.Length &&
                                     char.IsNumber(buffer[^1]) && char.IsNumber(text[index + 1]);
                if ("。！？!?；;\n\r".Contains(current) || (comma && !groupedNumber))
                {
                    Finish();
                    continue;
                }
            }
            buffer.Append(current);
        }

        Finish();
        return result;
    }

    public static string StripSpeech(string text) =>
        Regex.Replace(
            Regex.Replace(text, """^(?:(?:嗯+|呃+|额+|那个|然后|就是|麻烦你|麻烦|能不能帮我|请你|请(?!假|求)|帮我|帮忙|给我|我想要|我想|我希望|希望你|能否帮我)[，、,\s]*)+""", ""),
            """(?:呗|吧|啊|呀|呢|嘛)+$""", "");

    private static string Key(string text)
    {
        string body = Regex.Replace(text, """^(?:原句|原话|原始输入|原始需求|用户需求|用户输入|目标|任务|需求|指令|提示词|改写结果)\s*[:：]\s*""", "");
        var compact = new StringBuilder();
        foreach (string part in StringInfo.GetTextElementEnumerator(body.ToLowerInvariant()).AsEnumerable())
        {
            if (Rune.TryGetRuneAt(part, 0, out var leading) &&
                (Rune.IsLetter(leading) || Rune.IsNumber(leading)))
                compact.Append(part);
        }
        return StripSpeech(compact.ToString()).Replace("一下", "");
    }

    public static bool IsGreeting(string input) =>
        Greetings.Contains(Regex.Replace(input, @"^[\s\p{P}]+|[\s\p{P}]+$", "").ToLowerInvariant());

    public static bool ShouldReturnOriginal(string input)
    {
        string text = input.Trim();
        if (text.Length == 0)
            return false;
        if (Regex.IsMatch(text, """^(?:请)?(?:不(?:要|用)改写|原样返回|照原样发回)(?:原句|这句话)?(?:[。！!，,：:]|$)"""))
            return true;
        string key = Key(text);
        return key.Length == 0 || Greetings.Contains(key);
    }

    public static bool Accepts(string source, string output)
    {
        string original = Key(source);
        string rewritten = Key(output);
        if (original.Length == 0 || rewritten.Length == 0 || original == rewritten)
            return false;
        if (original.CharacterCount() >= 6 && rewritten.Contains(original, StringComparison.Ordinal))
            return false;

        var seen = new HashSet<string>();
        foreach (var sentence in Clauses(output, sentencesOnly: true).Select(Key))
        {
            if (sentence.Length != 0 && (sentence == original || !seen.Add(sentence)))
                return false;
        }

        var parts = Clauses(output).Select(Key).ToHashSet();
        if (parts.Contains(original))
            return false;
        foreach (var part in Clauses(source))
        {
            string token = Key(part);
            int length = token.CharacterCount();
            if (length < 4 || (!parts.Contains(token) &&
                              (length < 8 || !rewritten.Contains(token, StringComparison.Ordinal))))
                continue;
            if (!Regex.IsMatch(token, "^(?:也?不|别|只|仅|须|需|必须|保留|保持|确保|禁止|限制|最多|至少|原样|排除|不得|前提|字数|总预算)"))
                return false;
        }

        return true;
    }

    private static IEnumerable<string> AsEnumerable(this TextElementEnumerator enumerator)
    {
        while (enumerator.MoveNext())
            yield return enumerator.GetTextElement();
    }
}
