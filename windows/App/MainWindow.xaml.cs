using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using PromptMythmaker.Audio;
using PromptMythmaker.Core;

namespace PromptMythmaker.App;

public partial class MainWindow : Window
{
    private readonly LocalDictation dictation = new();
    private readonly DispatcherTimer statusTimer = new() { Interval = TimeSpan.FromSeconds(3.5) };
    private CancellationTokenSource? rewrite;
    private CancellationTokenSource? speech;
    private TextComposition? composition;
    private bool compositionEnding;
    private CodexTranslator.Connection? agent = CodexTranslator.Installed();
    private bool online;
    private bool recognizing;
    private bool updatingInput;
    private string capturedInput = "";
    private int capturedStart;
    private int capturedLength;
    private Translation? result;
    private string resultSource = "";

    public MainWindow()
    {
        InitializeComponent();
        UpdateAgentHint();
        statusTimer.Tick += (_, _) => SetStatus(null);
        InputBox.AddHandler(TextCompositionManager.PreviewTextInputStartEvent,
            new TextCompositionEventHandler(OnCompositionChanging), true);
        InputBox.AddHandler(TextCompositionManager.PreviewTextInputUpdateEvent,
            new TextCompositionEventHandler(OnCompositionChanging), true);
        InputBox.AddHandler(TextCompositionManager.PreviewTextInputEvent,
            new TextCompositionEventHandler(OnCompositionCommitted), true);
        InputBox.LostKeyboardFocus += (_, _) => composition = null;
        Refresh();
    }

    private static bool Animate => SystemParameters.ClientAreaAnimation;
    private bool Composing => composition is not null || compositionEnding;

    private void OnContentRendered(object? sender, EventArgs args)
    {
        Width = Math.Max(MinWidth, Math.Min(Width, SystemParameters.WorkArea.Width - 24));
        MaxHeight = Math.Max(MinHeight, Math.Min(MaxHeight, SystemParameters.WorkArea.Height - 24));
        InputBox.Focus();
    }

    private void OnCompositionChanging(object sender, TextCompositionEventArgs args)
    {
        composition = args.TextComposition;
        Placeholder.Visibility = Visibility.Collapsed;
    }

    private void OnCompositionCommitted(object sender, TextCompositionEventArgs args)
    {
        if (composition is null)
            return;
        composition = null;
        compositionEnding = true;
        Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() =>
        {
            compositionEnding = false;
            RefreshPlaceholder();
        }));
    }

    private async void OnWindowKeyDown(object sender, KeyEventArgs args)
    {
        if (args.Key is Key.ImeProcessed or Key.DeadCharProcessed || Composing)
            return;

        var modifiers = Keyboard.Modifiers;
        if (args.Key == Key.Escape && (rewrite is not null || speech is not null || ReferencesPopup.IsOpen))
        {
            args.Handled = true;
            if (ReferencesPopup.IsOpen)
                HideReferences();
            else
                CancelActiveWork();
        }
        else if (args.Key == Key.Enter && InputBox.IsKeyboardFocusWithin && modifiers == ModifierKeys.None)
        {
            args.Handled = true;
            if (!args.IsRepeat)
                await SubmitAsync();
        }
    }

    private void OnInputChanged(object sender, TextChangedEventArgs args)
    {
        if (!IsInitialized || updatingInput)
            return;
        if (rewrite is not null)
            CancelRewrite();
        if (result is not null)
            ClearResult();
        SetStatus(null);
        Refresh();
    }

    private void SetInput(string value, int caret)
    {
        updatingInput = true;
        try
        {
            InputBox.IsUndoEnabled = false;
            InputBox.Text = value;
            InputBox.Select(caret, 0);
        }
        finally
        {
            InputBox.IsUndoEnabled = true;
            updatingInput = false;
        }
    }

    private async void SubmitClick(object sender, RoutedEventArgs args) => await SubmitAsync();

    private async Task SubmitAsync()
    {
        if (rewrite is not null)
        {
            CancelActiveWork();
            return;
        }
        if (recognizing || Composing)
            return;
        if (speech is not null)
        {
            await FinishSpeechAsync(submitAfter: true);
            return;
        }
        if (string.IsNullOrWhiteSpace(InputBox.Text))
        {
            InputBox.Focus();
            return;
        }
        await RewriteAsync(InputBox.Text, online);
    }

    private async void UseLocalClick(object sender, RoutedEventArgs args)
    {
        if (rewrite is null || !UseLocalButton.IsVisible)
            return;
        var source = InputBox.Text;
        CancelRewrite();
        await RewriteAsync(source, callOnline: false, usedLocal: true, playIntake: false);
    }

    private async Task RewriteAsync(string source, bool callOnline, bool usedLocal = false, bool playIntake = true)
    {
        var attempt = new CancellationTokenSource();
        rewrite = attempt;
        var token = attempt.Token;
        ReferencesPopup.IsOpen = false;
        Refresh();
        SetStatus(callOnline ? "正在联网翻译…" : "正在改写…", allowLocal: callOnline);
        var intake = Animate && playIntake;
        if (intake)
            PlayWordFlight(source, towardMascot: true);
        var animation = intake ? Task.Delay(220, token) : Task.CompletedTask;
        var request = source.Trim();
        var failedOnline = false;
        var notice = usedLocal ? "已用本机改写。" : null;
        try
        {
            Translation output;
            if (callOnline && agent is not null)
            {
                try
                {
                    output = await CodexTranslator.TranslateAsync(request, token, agent);
                    if (output.Disposition == Disposition.Unchanged && !RewritePolicy.ShouldReturnOriginal(request))
                    {
                        notice = "联网未改写，已使用本机规则。";
                        output = await Task.Run(() => OfflineTranslator.Translate(request), token);
                    }
                }
                catch (Exception) when (!token.IsCancellationRequested)
                {
                    UseLocalButton.Visibility = Visibility.Collapsed;
                    SetStatus("联网暂不可用，正在使用本机规则…");
                    failedOnline = true;
                    notice = "联网未完成，已转为本地翻译。可检查登录，或复制配置提示词发给你的 Agent。";
                    output = await Task.Run(() => OfflineTranslator.Translate(request), token);
                }
            }
            else
            {
                output = await Task.Run(() => OfflineTranslator.Translate(request), token);
            }
            await animation;
            if (!ReferenceEquals(rewrite, attempt))
                return;
            rewrite = null;
            if (output.Disposition == Disposition.Unchanged || !output.IsValidFor(source))
                output = Translation.Unchanged(source);
            if (!failedOnline && output.Disposition == Disposition.Unchanged && !RewritePolicy.ShouldReturnOriginal(source))
                notice = "未找到合适的改写，已保留原句。可补充用途或期望的结果。";
            PresentResult(output, source);
            SetStatus(notice, dismiss: !failedOnline, offerSetup: failedOnline);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
            // The cancelling action already updated the window.
        }
        catch (Exception)
        {
            if (ReferenceEquals(rewrite, attempt))
                SetStatus("改写失败。原句已保留，可再试一次。", dismiss: true);
        }
        finally
        {
            if (ReferenceEquals(rewrite, attempt))
            {
                rewrite = null;
                Refresh();
            }
            attempt.Dispose();
        }
    }

    private void CancelRewrite()
    {
        var current = rewrite;
        rewrite = null;
        current?.Cancel();
        WordLayer.Children.Clear();
    }

    private void PresentResult(Translation output, string source)
    {
        result = output;
        resultSource = source;
        SetInput("", 0);
        RenderResult(output);
        Refresh();
        FitContent();
        InputBox.Focus();
        if (!Animate)
            return;
        UpdateLayout();
        PlayWordFlight(output.Prompt, towardMascot: false);
        ResultCard.BeginAnimation(OpacityProperty, new DoubleAnimation(0.24, 1, TimeSpan.FromMilliseconds(180)));
    }

    private void RenderResult(Translation output)
    {
        var paragraphs = ResultBox.Document.Blocks;
        paragraphs.Clear();
        var lines = output.Prompt.ReplaceLineEndings("\n").Split('\n');
        string[] candidates = output.ReferenceIds.Contains("benchmark")
            ? ["中位耗时", "中位数", "同样的条件"]
            : output.ReferenceIds.Any(id => id is "wishPrevent" or "repro" or "prove")
                ? ["回归测试", "重复原操作", "同一路径"]
                : [];
        var highlight = candidates.FirstOrDefault(output.Prompt.Contains);
        var first = true;
        foreach (var line in lines)
        {
            if (line.Length == 0 && lines.Length > 1 && output.Disposition != Disposition.Unchanged)
                continue;
            var paragraph = new Paragraph { Margin = new Thickness(0, 0, 0, 5) };
            var length = new StringInfo(line).LengthInTextElements;
            var isOpener = first && output.Disposition == Disposition.Rewritten &&
                length is >= 1 and <= 34;
            if (isOpener)
            {
                paragraph.FontSize = length <= 23 ? 24 : 21;
                paragraph.FontWeight = FontWeights.SemiBold;
                paragraph.Foreground = (Brush)FindResource("TextBrush");
            }
            var start = highlight is null ? -1 : line.IndexOf(highlight, StringComparison.Ordinal);
            if (highlight is not null && start >= 0)
            {
                paragraph.Inlines.Add(new Run(line[..start]));
                paragraph.Inlines.Add(new Run(highlight)
                {
                    Foreground = (Brush)FindResource("HighlightBrush"),
                    TextDecorations = TextDecorations.Underline
                });
                paragraph.Inlines.Add(new Run(line[(start + highlight.Length)..]));
                highlight = null;
            }
            else
            {
                paragraph.Inlines.Add(new Run(line));
            }
            paragraphs.Add(paragraph);
            first = false;
        }
        ResultBox.ScrollToHome();
        AutomationProperties.SetName(ResultBox, output.Disposition switch
        {
            Disposition.Unchanged => "返回的原句",
            Disposition.Clarification => "需要补充",
            _ => "改写后的提示词"
        });
    }

    private void ClearResult()
    {
        ReferencesPopup.IsOpen = false;
        result = null;
        resultSource = "";
        ResultBox.Document.Blocks.Clear();
        ResultCard.BeginAnimation(OpacityProperty, null);
        WordLayer.Children.Clear();
        FitContent();
    }

    private void RestoreOriginal(object sender, RoutedEventArgs args) => RestoreOriginal();

    private void RestoreOriginal()
    {
        if (result is null || speech is not null)
            return;
        var source = resultSource;
        ClearResult();
        SetInput(source, source.Length);
        SetStatus(null);
        Refresh();
        InputBox.Focus();
        InputBox.ScrollToEnd();
    }

    private void Reset()
    {
        CancelRewrite();
        CancelSpeech();
        ClearResult();
        SetInput("", 0);
        SetStatus(null);
        Refresh();
        InputBox.Focus();
    }

    private void CancelActiveWork()
    {
        CancelRewrite();
        CancelSpeech();
        SetStatus("已取消。", dismiss: true);
        Refresh();
        InputBox.Focus();
    }

    private async void ToggleMic(object sender, RoutedEventArgs args) => await ToggleDictationAsync();

    private async Task ToggleDictationAsync()
    {
        if (rewrite is not null || recognizing || Composing)
            return;
        if (speech is not null)
        {
            await FinishSpeechAsync(submitAfter: false);
            return;
        }
        ReferencesPopup.IsOpen = false;
        capturedInput = InputBox.Text;
        capturedStart = InputBox.SelectionStart;
        capturedLength = InputBox.SelectionLength;
        try
        {
            dictation.Start();
            speech = new CancellationTokenSource();
            SetStatus("正在听写普通话，再点一次声波结束。");
        }
        catch (InvalidOperationException error)
        {
            SetStatus(error.Message);
        }
        catch (Exception)
        {
            SetStatus("无法启动麦克风。可检查 Windows 麦克风权限后重试。");
        }
        Refresh();
    }

    private async Task FinishSpeechAsync(bool submitAfter)
    {
        if (speech is not { } active || recognizing)
            return;
        recognizing = true;
        Refresh();
        SetStatus("正在识别普通话…");
        var addedText = false;
        try
        {
            var transcript = await dictation.StopAsync(active.Token);
            if (!ReferenceEquals(speech, active))
                return;
            if (string.IsNullOrWhiteSpace(transcript))
            {
                SetStatus("没有识别到普通话。", dismiss: true);
                return;
            }
            var updated = capturedInput[..capturedStart] + transcript + capturedInput[(capturedStart + capturedLength)..];
            ClearResult();
            SetInput(updated, capturedStart + transcript.Length);
            SetStatus(null);
            addedText = true;
        }
        catch (OperationCanceledException) when (active.IsCancellationRequested)
        {
            // The cancelling action already updated the window.
        }
        catch (InvalidOperationException error)
        {
            if (ReferenceEquals(speech, active))
                SetStatus(error.Message);
        }
        catch (Exception)
        {
            if (ReferenceEquals(speech, active))
                SetStatus("普通话听写失败。原句已保留。");
        }
        finally
        {
            if (ReferenceEquals(speech, active))
            {
                speech = null;
                recognizing = false;
                Refresh();
                InputBox.Focus();
            }
            active.Dispose();
        }
        if (submitAfter && addedText)
            await SubmitAsync();
    }

    private void CancelSpeech()
    {
        var active = speech;
        if (active is null)
            return;
        speech = null;
        active.Cancel();
        dictation.Cancel();
        if (!recognizing)
            active.Dispose();
        recognizing = false;
    }

    private void ShowModes(object sender, RoutedEventArgs args)
    {
        if (ModeButton.ContextMenu is not { } menu)
            return;
        menu.PlacementTarget = ModeButton;
        menu.IsOpen = true;
    }

    private void ChooseLocalMode(object sender, RoutedEventArgs args) => SetMode(false);

    private void UpdateAgentHint()
    {
        OnlineModeItem.ToolTip = agent is null ? "查看如何连接你自己的 Agent" :
            $"提交时将本次原话交给 {agent.Name}，可能消耗账号额度";
    }

    private void ChooseOnlineMode(object sender, RoutedEventArgs args)
    {
        agent = CodexTranslator.Installed();
        UpdateAgentHint();
        SetMode(agent is not null);
        if (agent is null)
            SetStatus("联网翻译使用你自己的账号。\n复制提示词发给你的 Agent，配好后再点「联网」。",
                offerSetup: true);
    }

    private void CopyAgentSetup(object sender, RoutedEventArgs args)
    {
        var prompt = CodexTranslator.SetupPrompt();
        if (prompt.Length > 0)
        {
            try
            {
                Clipboard.SetText(prompt, TextDataFormat.UnicodeText);
                SetStatus("已复制。请发给能操作这台电脑的 Agent，配置完成后再点「联网」。");
                return;
            }
            catch (ExternalException) { SetStatus("剪贴板正被占用，请重试。", offerSetup: true); return; }
        }
        SetStatus("请从项目说明中复制联网配置提示词。");
    }

    private void SetMode(bool enabled)
    {
        online = enabled;
        LocalModeItem.IsChecked = !online;
        OnlineModeItem.IsChecked = online;
        ModeButton.Content = online ? "联网 ▾" : "本地 ▾";
        SetStatus(online ? $"提交时会向 {agent?.Name} 发送本次原话，可能消耗账号额度。" : null, dismiss: true);
        InputBox.Focus();
    }

    private async void CopyClick(object sender, RoutedEventArgs args) => await CopyAsync();

    private async Task CopyAsync()
    {
        if (result is not { } output || output.Disposition == Disposition.Clarification || !output.IsValidFor(resultSource))
            return;
        for (var attempt = 0; attempt < 3 && ReferenceEquals(result, output); attempt++)
        {
            try
            {
                Clipboard.SetText(output.Prompt, TextDataFormat.UnicodeText);
                SetStatus("已复制。", dismiss: true);
                return;
            }
            catch (ExternalException)
            {
                await Task.Delay(45);
            }
        }
        if (ReferenceEquals(result, output))
            SetStatus("剪贴板正被占用，请稍后再复制。", dismiss: true);
    }

    private void ToggleReferences(object sender, RoutedEventArgs args) => ToggleReferences();

    private void ToggleReferences()
    {
        if (ReferencesPopup.IsOpen)
        {
            HideReferences();
            return;
        }
        if (result is not { } output || output.ReferenceIds.Count == 0)
            return;
        ReferencesList.Children.Clear();
        Hyperlink? firstLink = null;
        foreach (var reference in ReferenceLibrary.Get(output.ReferenceIds))
        {
            var adjustment = reference.Application;
            if (output.ReferenceApplications?.TryGetValue(reference.Id, out var applied) == true)
                adjustment = applied;
            var group = new StackPanel { Margin = new Thickness(0, 9, 0, 7) };
            group.Children.Add(new TextBlock
            {
                Text = reference.Idea, TextWrapping = TextWrapping.Wrap,
                FontSize = 14, FontWeight = FontWeights.SemiBold
            });
            var link = new Hyperlink(new Run(reference.Source + " ↗"))
            {
                Foreground = (Brush)FindResource("AccentBrush"), ToolTip = reference.Address
            };
            link.Click += (_, _) => OpenReference(reference.Address);
            var linkLine = new TextBlock { Margin = new Thickness(0, 4, 0, 4), TextWrapping = TextWrapping.Wrap };
            linkLine.Inlines.Add(link);
            group.Children.Add(linkLine);
            firstLink ??= link;
            group.Children.Add(new TextBlock
            {
                Text = "“" + reference.Quote + "”", Foreground = (Brush)FindResource("MutedBrush"),
                TextWrapping = TextWrapping.Wrap
            });
            group.Children.Add(new TextBlock
            {
                Text = adjustment, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6, 0, 0)
            });
            ReferencesList.Children.Add(group);
        }
        ReferencesPopup.IsOpen = true;
        Dispatcher.BeginInvoke(DispatcherPriority.Input, new Action(() =>
        {
            if (ReferencesPopup.IsOpen)
                firstLink?.Focus();
        }));
    }

    private void OpenReference(string address)
    {
        if (!Uri.TryCreate(address, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps)
            return;
        try
        {
            using var browser = Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true });
        }
        catch (System.ComponentModel.Win32Exception)
        {
            HideReferences();
            SetStatus("无法打开默认浏览器。", dismiss: true);
        }
    }

    private void OnReferenceKeyDown(object sender, KeyEventArgs args)
    {
        if (args.Key == Key.Escape)
        {
            args.Handled = true;
            HideReferences();
        }
    }

    private void CloseReferences(object sender, RoutedEventArgs args) => HideReferences();

    private void HideReferences()
    {
        ReferencesPopup.IsOpen = false;
        ReferencesButton.Focus();
    }

    private void Refresh()
    {
        var running = rewrite is not null;
        var recording = speech is not null;
        var resultShown = result is not null;
        var clarification = result?.Disposition == Disposition.Clarification;
        ResultCard.Visibility = ShowIf(resultShown);
        ReferencesButton.Visibility = ShowIf(result?.ReferenceIds.Count > 0);
        CopyButton.Visibility = ShowIf(resultShown && !clarification);
        CopyButton.Content = result?.Disposition == Disposition.Unchanged ? "复制原句" : "复制提示词";
        EditButton.Content = clarification ? "补充原句" : "编辑原句";
        EditButton.IsEnabled = !recording;
        SubmitButton.IsEnabled = !recognizing;
        SubmitButton.ToolTip = running ? "取消改写 · Esc" : "生成提示词 · Enter";
        AutomationProperties.SetName(SubmitButton, running ? "取消改写" : "生成提示词");
        CancelBadge.Visibility = ShowIf(running);
        MicWave.Visibility = ShowIf(!recording);
        MicStop.Visibility = ShowIf(recording && !recognizing);
        MicBusy.Visibility = ShowIf(recognizing);
        MicButton.IsEnabled = !running && !recognizing;
        MicButton.ToolTip = recording ? "结束听写" : "普通话听写";
        AutomationProperties.SetName(MicButton, recognizing ? "正在识别" : recording ? "结束听写" : "开始中文听写");
        ModeButton.IsEnabled = !running && !recording;
        InputBox.IsReadOnly = recording;
        RefreshPlaceholder();
        FitContent();
    }

    private void RefreshPlaceholder()
    {
        Placeholder.Text = result is null ? "输入一句话…" : "再来一句…";
        Placeholder.Visibility = ShowIf(InputBox.Text.Length == 0 && !Composing);
    }

    private void SetStatus(string? message, bool dismiss = false, bool allowLocal = false, bool offerSetup = false)
    {
        statusTimer.Stop();
        StatusText.Text = message ?? "";
        UseLocalButton.Visibility = ShowIf(allowLocal);
        CopySetupButton.Visibility = ShowIf(offerSetup);
        StatusRow.Visibility = ShowIf(message is not null || allowLocal);
        if (message is not null)
        {
            var peer = UIElementAutomationPeer.FromElement(StatusText) ??
                UIElementAutomationPeer.CreatePeerForElement(StatusText);
            peer?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            if (dismiss)
                statusTimer.Start();
        }
        FitContent();
    }

    private void FitContent()
    {
        if (SizeToContent != SizeToContent.Height)
            SizeToContent = SizeToContent.Height;
    }

    private void PlayWordFlight(string phrase, bool towardMascot)
    {
        if (!IsLoaded)
            return;
        WordLayer.Children.Clear();
        var text = new StringInfo(phrase.ReplaceLineEndings(" ").Trim());
        var length = Math.Min(text.LengthInTextElements, 16);
        if (length == 0)
            return;
        var mouth = Mascot.TranslatePoint(new Point(Mascot.ActualWidth * 0.48, Mascot.ActualHeight * 0.61), WordLayer);
        var surface = towardMascot ? InputBox : (FrameworkElement)ResultBox;
        var origin = surface.TranslatePoint(new Point(5, 9), WordLayer);
        for (var offset = 0; offset < length; offset += 4)
        {
            var word = new TextBlock
            {
                Text = text.SubstringByTextElements(offset, Math.Min(4, length - offset)),
                Foreground = (Brush)FindResource("AccentBrush"), FontSize = 13,
                RenderTransform = new TranslateTransform()
            };
            var edge = new Point(origin.X + offset * 10, origin.Y);
            var from = towardMascot ? edge : mouth;
            var to = towardMascot ? mouth : edge;
            Canvas.SetLeft(word, from.X);
            Canvas.SetTop(word, from.Y);
            WordLayer.Children.Add(word);
            var duration = TimeSpan.FromMilliseconds(165);
            var begin = TimeSpan.FromMilliseconds(offset * 3);
            var movement = (TranslateTransform)word.RenderTransform;
            movement.BeginAnimation(TranslateTransform.XProperty, FlightAnimation(0, to.X - from.X, begin, duration));
            movement.BeginAnimation(TranslateTransform.YProperty, FlightAnimation(0, to.Y - from.Y, begin, duration));
            var fade = FlightAnimation(0.72, 0, begin, duration);
            fade.Completed += (_, _) => WordLayer.Children.Remove(word);
            word.BeginAnimation(OpacityProperty, fade);
        }
    }

    private static DoubleAnimation FlightAnimation(double from, double to, TimeSpan start, TimeSpan duration) =>
        new(from, to, duration)
        {
            BeginTime = start, EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseInOut }
        };

    private static Visibility ShowIf(bool condition) => condition ? Visibility.Visible : Visibility.Collapsed;

    private void TogglePin(object sender, RoutedEventArgs args) => SetPinned(!Topmost);

    private void SetPinned(bool pinned)
    {
        Topmost = pinned;
        PinButton.Content = pinned ? "\uE77A" : "\uE718";
        PinButton.Foreground = (Brush)FindResource(pinned ? "AccentBrush" : "TextBrush");
        PinButton.ToolTip = pinned ? "取消置顶" : "窗口置顶";
        AutomationProperties.SetName(PinButton, pinned ? "取消置顶" : "窗口置顶");
    }

    private void MinimizeWindow(object sender, RoutedEventArgs args) => SystemCommands.MinimizeWindow(this);
    private void CloseWindow(object sender, RoutedEventArgs args) => SystemCommands.CloseWindow(this);

    private void OnStateChanged(object? sender, EventArgs args)
    {
        if (WindowState == WindowState.Minimized && speech is not null)
        {
            CancelSpeech();
            SetStatus(null);
            Refresh();
        }
    }

    protected override void OnClosed(EventArgs args)
    {
        statusTimer.Stop();
        CancelRewrite();
        CancelSpeech();
        dictation.Dispose();
        base.OnClosed(args);
    }
}
