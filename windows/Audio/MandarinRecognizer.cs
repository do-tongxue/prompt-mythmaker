using System.ComponentModel;
using System.Text;
using Microsoft.VisualBasic;
using Whisper.net;

namespace PromptMythmaker.Audio;

internal static class MandarinRecognizer
{
    internal static string ModelPath => Path.Combine(AppContext.BaseDirectory, "models", "ggml-base-q5_1.bin");

    internal static void CheckPrerequisites()
    {
        using (var model = OpenModel())
        {
            Span<byte> signature = stackalloc byte[4];
            try
            {
                model.ReadExactly(signature);
            }
            catch (EndOfStreamException error)
            {
                throw InvalidModel(error);
            }
            catch (IOException error)
            {
                throw UnreadableModel(error);
            }
            if (!signature.SequenceEqual("lmgg"u8)) throw InvalidModel();
        }

        try
        {
            // Load the engine before recording so a missing native library does not discard speech.
            _ = WhisperFactory.GetRuntimeInfo();
        }
        catch (Exception error)
        {
            throw NativeFailure(error);
        }
    }

    internal static async Task<string> TranscribeAsync(float[] samples, CancellationToken cancellationToken)
    {
        // Do not pass empty or digitally silent audio to the speech model.
        if (samples.Length < 4_000 || !samples.Any(sample => sample != 0))
        {
            return string.Empty;
        }

        cancellationToken.ThrowIfCancellationRequested();
        using var model = OpenModel();
        try
        {
            // Open through .NET to preserve non-ASCII Windows paths, including Chinese folder names.
            using var factory = WhisperFactory.FromStream(model, new WhisperFactoryOptions { UseGpu = false }, leaveOpen: true);
            await using var processor = factory.CreateBuilder()
                .WithLanguage("zh")
                .WithThreads(Math.Clamp(Environment.ProcessorCount, 1, 4))
                .Build();

            var transcript = new StringBuilder();
            await foreach (var segment in processor.ProcessAsync(samples, cancellationToken))
            {
                transcript.Append(segment.Text);
            }
            cancellationToken.ThrowIfCancellationRequested();
            return SimplifyChinese(transcript.ToString().Trim());
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (WhisperModelLoadException error)
        {
            throw InvalidModel(error);
        }
        catch (IOException error)
        {
            throw UnreadableModel(error);
        }
        catch (Exception error) when (error is DllNotFoundException or BadImageFormatException or EntryPointNotFoundException or Win32Exception)
        {
            throw NativeFailure(error);
        }
        catch (WhisperProcessingException error)
        {
            throw new InvalidOperationException($"普通话识别中断。请重试（Whisper {error.ErrorCode}）。", error);
        }
        catch (Exception error)
        {
            throw new InvalidOperationException($"普通话识别中断。请重试（{ErrorCode(error)}）。", error);
        }
    }

    private static FileStream OpenModel()
    {
        try
        {
            return File.OpenRead(ModelPath);
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException)
        {
            throw new InvalidOperationException("找不到离线普通话模型。请完整解压 Windows 版 ZIP，再打开 PixelPotato.exe。", error);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            throw UnreadableModel(error);
        }
    }

    private static InvalidOperationException InvalidModel(Exception? error = null) =>
        new("离线普通话模型无法加载。请重新解压完整的 Windows 版 ZIP。", error);

    private static InvalidOperationException UnreadableModel(Exception error) =>
        new($"离线普通话模型无法读取。请重新解压到可访问的文件夹（{ErrorCode(error)}）。", error);

    private static InvalidOperationException NativeFailure(Exception error) =>
        new($"无法启动离线听写引擎。请完整解压 Windows 版 ZIP（{ErrorCode(error)}）。", error);

    private static string ErrorCode(Exception error)
    {
        while (true)
        {
            if (error is Win32Exception native) return $"Win32 {native.NativeErrorCode}";
            if (error.InnerException is not { } inner) return $"{error.GetType().Name} 0x{error.HResult:X8}";
            error = inner;
        }
    }

    private static string SimplifyChinese(string text)
    {
        if (!OperatingSystem.IsWindows() || text.Length == 0)
        {
            return text;
        }

        try
        {
            return Strings.StrConv(text, VbStrConv.SimplifiedChinese, 0x0804) ?? text;
        }
        catch (ArgumentException)
        {
            // Preserve the transcript if Chinese character conversion is unavailable on this machine.
            return text;
        }
    }
}
