namespace PromptMythmaker.Core;

internal sealed partial class Brief
{
    internal (string Goal, string Check, bool Repair)? ReviewRequest(bool noChanges)
    {
        const string repairHeader = "^(?:bug *修复|修复 *bug|故障修复|问题修复)$";
        bool repair = Tasks.Count > 0 && Tasks[0].Matches(repairHeader);
        int first = repair ? 1 : 0;
        if (Tasks.Count <= first + 1)
            return null;

        const string review = "(?:现在|这次|这回)?(?:要|想|先|只|仅)?(?:检查|排查|审查|核查|评估|梳理|看一?看|看一下|查一查|查清|分析|诊断|复盘|查|看)(?:一下|下)?";
        if (Tasks[first].Rewrite((review + "(.{2,90})", "$1")) is not { } subject)
            return null;

        const string context = "(?:因为|由于|鉴于|原因是|背景[是：:]|现状[是：:]|目前|现在)";
        const string actor = "(?:有|很多|不少|有些|部分|一些|多位|多名|曾有)?(?:测试用户|用户|人|客户|同事|读者|商家|供应商)";
        const string style = "(?:样式|风格|口吻|语气|写法|表达方式|形式|提示词)";
        var details = new List<string>();
        bool sawContext = false;
        bool requestedChange = false;
        foreach (var part in Tasks.Skip(first + 1))
        {
            var report = part.Find("^(?:" + context + ")?[：: ]*(" + actor + ")(?:反馈|反映|报告|说)[：: ]*(.+)$");
            if (report.Success)
            {
                string symptom = report.Groups[2].Value;
                if (symptom.Matches("^(?:发什么返[回还]什么|发什么回什么|输入什么返回什么|直接返回原文|原样返回)$"))
                    symptom = "无论输入什么内容，输出都与原文相同";
                details.Add($"反馈来源是{report.Groups[1].Value}，提到的现象是「{symptom}」");
                sawContext = true;
                continue;
            }

            if (part.Rewrite((context + "[：: ]*(.+)", "把「$1」纳入核查背景")) is { } background)
            {
                details.Add(background);
                sawContext = true;
                continue;
            }

            var outcome = part.Rewrite(
                ("(?:尽量|最好)(?:能够|可以|能)?(?:把|将)(.+?)(?:翻译成|翻成|改写成|改成|整理成)(.+" + style + ")", "改写$1时，尽量符合「$2」"),
                ("(?:最好|希望|期望)(?:能够|可以|能)?保留(.+)", "沿用$1"),
                ("(?:希望|期望|目标是|目的是|尽量|最好)(?:能够|可以|能)?(?:让|使)?(.+)", "预期结果是$1"),
                ("(?:如何|怎么|怎样|能不能|有没有办法)(.+)", "提出能$1的办法，并说明各自适用条件"),
                ("(?:最后|最终|完成后)(?:请)?(?:用|给出?|输出|列出|整理成)(?:我)?(.+)", "最终交付$1"),
                ("(?:检查|排查|看|查|分析)(?:一下|下)?(?:是)?(?:什么问题|什么原因|怎么回事|原因)", "说明问题原因"));
            if (outcome is null)
                return null;

            details.Add(outcome);
            requestedChange |= part.Matches("^(?:如何|怎么|怎样|能不能|有没有办法|最后|最终|完成后|希望|期望|目标是|目的是|尽量|最好)");
        }

        if (!sawContext && !requestedChange)
            return null;

        repair &= !noChanges;
        string check = sawContext
            ? "用可取得的样例复现反馈现象，记录预期和实际结果，指出流程最先偏离预期的地方，并给出判断依据。"
            : "用现有材料核对关键判断，说明结论的依据，并标出需要补充的信息。";
        if (requestedChange)
            check += "给出可执行的建议，并列出能验证效果的代表性案例及其预期结果。";
        if (repair)
            check += "修复根因后，用原样例和正常用例做回归测试，报告修复前后的结果。";

        return (string.Join("。", details.Prepend($"核查「{subject}」")), check, repair);
    }
}
