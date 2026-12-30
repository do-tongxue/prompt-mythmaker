namespace PromptMythmaker.Core;

internal sealed partial class Brief
{
    // Strip only words accounted for by the performance recipe.
    // A measured goal takes precedence over an aspirational one.
    internal (string Goal, bool Measured)? Performance(bool review, bool modest)
    {
        string? scope = null;
        string? target = null;
        string? baseline = null;
        const string number = "(?:[0-9][0-9,]*(?:[.．][0-9]+)?|[零一二两三四五六七八九十百千万亿半]+)";
        const string unit = """\s*(?:倍|[x×]|%|％|毫秒|分钟|秒|ms|sec|s|帧|fps)""";
        const string metric = number + unit;
        const string filler = """(?:程序|软件|应用|这个|那个|这款|现在|目前|它|然后|就是|感觉|希望|帮我|给我|想让|只想|只要|一点儿|一点|一下|一些|有点儿|有点|非常|实在|特别|一直|老是|还是|真的|稍微|小幅|就好|就够|即可|就行|运行速度|运行起来|运行|执行时间|耗时|时间|速度|性能|延迟|提上去|提起来|提一提|变得|更流畅|流畅|顺畅|优化|改善|提高|提升|加快|加速|提速|更快|快|慢|卡顿|卡|缓慢|变快|问题|尽可能|可以|大概|估计|估算|估|能|多少|太|很|再|了|把|让|的|得|地|点|些|并|到|至|\s)""";
        foreach (var part in Tasks)
        {
            string subject = part.Replacing("^(?:先|只想|只要|只需|就想|只|仅|评估|讨论|看看|检查|分析|了解|如何|怎么|能不能|让|把|将|使|这个|这款|那个|一下|尽量|尽可能|稍微|小幅|尝试|试一试|试试|试|优化一下|提高一下|提高|提升|缩短|加快一下|加快|提速|加速)+", "");
            var measurement = subject.Find("""(?:从\s*""" + metric + """\s*(?:降低到|降到|缩短到|减到|到)\s*)?(?:至少|最多|不超过|少于|不高于|低于|小于|大于|超过|约)?\s*""" + metric + "(?:以内|以下|以上|内)?");
            if (measurement.Success)
            {
                string amount = measurement.Value.Trim();
                bool relative = part.Matches("""(?:缩短|降低|减少|提升|提高|节省)\s*""" + metric);
                string qualifier = relative && !amount.Matches("[倍×x]") ? (part.Matches("提高|提升") ? "提高" : "减少") : "";
                if (!amount.StartsWith('从') && part.Matches("""(?:现在|目前|需要|要|耗时|用了)\s*""" + metric) &&
                    !part.Matches("目标|降到|降至|缩短到|减到|控制|以内"))
                {
                    baseline = amount;
                }
                else
                {
                    if (target is not null && target != qualifier + amount)
                        return null;
                    target = qualifier + amount;
                }

                subject = subject.Remove(measurement.Index, measurement.Length);
                if (baseline is not null)
                    subject = subject.Replacing("""(?:现在|目前|需要|要|用了)\s*$""", "");
            }

            if (subject.Matches("^" + filler + "*$"))
                continue;
            subject = subject.Replacing("""(?:的?运行速度|运行起来|运行|执行|跑得|的?速度|性能|卡顿|缓慢|有点|特别|非常|实在|太|很|稍微|小幅|更快|加快|加速|变快|提速|慢|卡|快|提高|提升|优化|缩短|降低|降|减少|控制|压缩|时长|耗时|时间|一下|一点儿?|一?些|可以|能|多少|起来|了|到|至|的时候|期间|时|的|\s)+$""", "").Trim();
            if (subject.Length == 0 || subject.Matches("^" + filler + "*$"))
                continue;
            if (subject.Matches("不要|不改|不对|不过|只是|而是|^先|^只|^帮我|^请|[：:]|慢了|卡了") ||
                (scope is not null && scope != subject))
                return null;

            scope = subject.Replacing("的(加载|启动|响应|导出|导入)$", "$1");
        }

        string step = scope is null ? "用户卡住的那一步" : $"「{scope}」";
        string basis = baseline is null ? "" : $"以当前耗时 {baseline} 为基准，";
        if (target is not null)
        {
            string name = scope is null ? "程序" : (char.IsAscii(scope[^1]) ? scope + " " : scope);
            string goal;
            if (target.StartsWith('从'))
                goal = $"将{name}耗时" + target.Replacing("""^从\s*""", "从 ").Replacing("""\s*(降到|降低到|缩短到|减到|到)\s*""", "压缩至 ");
            else if (target.Matches("[倍x×]"))
                goal = $"让{name}的处理速度达到当前的 {target}";
            else if (target.Matches("^减少|^提高"))
                goal = $"使{name}{(Focus.Matches("提高|提升") ? "速度" : "耗时")}{target}";
            else
                goal = $"将{name}耗时控制在 {target}" + (target.Matches("内|以下|以上|低于|少于|不超过|至少|最多") ? "" : "以内");

            return (basis + (review ? $"评估「{goal}」的可行性" : goal), true);
        }

        if (review)
            return (basis + $"先评估{scope ?? "程序"}的提速空间", false);
        if (modest)
            return (basis + $"以小幅调整缩短{scope ?? "程序运行"}的耗时", false);
        return (basis + $"把{step}加速 100 倍", false);
    }

    internal string? Fault(bool prevent, bool fix, bool logsOnly)
    {
        const string symptoms = """闪退|崩溃|崩了|异常退出|突然退出|自动退出|报错|报了错|出错|卡死|死机|黑屏|白屏|打不开|无响应|没反应|故障|错误码|bug\b|crash|exception""";
        string? incident = null;
        string? scope = null;
        bool afterAction = false;
        foreach (var part in Tasks)
        {
            if (part.Matches("^(?:别|不要|不让|不再|避免|防止)(?:让它|让这个问题)?再?(?:发生|复发|出现)(?:了)?$") ||
                part.Matches("^(?:你)?(?:先|只)?(?:看看|看一下|查查|查一下|检查|排查|定位)(?:到底)?(?:是)?(?:哪儿|哪里|哪个环节)(?:出了?问题|有了?问题|出了?错)$"))
                continue;
            string topic = part;
            var match = part.Find(symptoms);
            if (match.Success)
            {
                string symptom = match.Value;
                if (incident is not null && incident != symptom)
                    return null;
                incident = symptom;
                topic = topic.Remove(match.Index, match.Length);
            }

            topic = topic.Replacing("^(?:能不能|能否|是否|可不可以|先|再|仅|只|就|处理|排查|检查|定位|复现|分析|查看|查|看一看|看看|看|一下|每次|每回|彻底|修复|解决|修好|这个|那个|这次|这款|软件|程序|应用|让|把|将|为什么|是什么|怎么|如何)+", "")
                .Replacing("""(?:检查|一下|这个|这次|怎么|如何|为什么|原因|日志|问题|故障|现象|不要再发生|不要发生|防止|避免|不再|发生|出现|解决|处理|改好|修复|修好|修|复现|最小改动|最小|优化下?|的时候|期间|时|一直|突然|老是|总是|(?<=时)总|经常|再|又|就|会|的|并|了|掉|\s)+$""", "").Trim();
            const string timing = "(?:之后|以后|后)(?:这个|该)?(?:应用程序|应用|程序|软件|系统)?$";
            if (topic.Matches(timing))
            {
                afterAction = true;
                topic = topic.Replacing(timing, "").Trim();
            }
            else
            {
                topic = topic.Replacing("(?:的时候|期间|时)(?:这个|该)?(?:应用程序|应用|程序|软件|系统)$", "").Trim();
            }

            if (topic.Length == 0)
                continue;
            if (topic.Matches("不对|^别|^不要|^只|^先|帮我|错误地") || (scope is not null && scope != topic))
                return null;
            scope = topic;
        }

        if (incident is null)
            return null;
        string trigger = scope is null ? "" : $"「{scope}」{(afterAction ? "后" : "时")}的";

        if (prevent)
            return trigger.Length == 0 ? "让这类闪退以后都不再发生" : $"修复{trigger}闪退，防止同类问题复发";
        if (logsOnly)
            return $"仅依据{scope ?? ""}{incident}日志判断故障原因";
        if (!fix)
            return $"查明{trigger}{incident}由什么触发";

        bool minimal = Focus.Matches("最小|别大改|不要大改|只修|仅修");
        string first = Focus.Contains("先复现", StringComparison.Ordinal) ? "先复现故障，再" : "";
        return first + (minimal ? "以最小改动" : "") + $"排除{trigger}{incident}问题";
    }
}
