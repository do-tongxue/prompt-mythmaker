using System.Buffers.Binary;
using System.Runtime.InteropServices;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace PromptMythmaker.Audio;

/// <summary>Owns one microphone session. Call its public methods on the window dispatcher.</summary>
public sealed class LocalDictation : IDisposable
{
    private const int SampleRate = 16_000;
    private const int SampleBytes = sizeof(short);
    private const int MinimumSamples = SampleRate / 4;
    private const int MaximumBytes = SampleRate * SampleBytes * 60 * 5;
    private Session? current;
    private bool disposed;

    public static bool IsAvailable => File.Exists(MandarinRecognizer.ModelPath);

    public void Start()
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        if (current is not null)
        {
            throw new InvalidOperationException("请先结束本次听写。");
        }
        MandarinRecognizer.CheckPrerequisites();

        Session? session = null;
        try
        {
            var recorder = new WasapiRecorderBuilder()
                .WithFormat(new WaveFormat(SampleRate, 16, 1))
                .Build();
            session = new Session(recorder);
            recorder.StartRecording();
            current = session;
        }
        catch (Exception error) when (error is COMException or UnauthorizedAccessException
            or InvalidOperationException or NotSupportedException)
        {
            session?.Dispose();
            throw new InvalidOperationException("无法启动麦克风，请检查 Windows 麦克风权限和输入设备。", error);
        }
    }

    public async Task<string> StopAsync(CancellationToken cancellationToken)
    {
        if (current is not { Finishing: false } session)
        {
            return string.Empty;
        }

        session.Finishing = true;
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, session.Cancellation.Token);
        try
        {
            var captureError = await session.StopInputAsync();
            linked.Token.ThrowIfCancellationRequested();
            if (session.OverLimit)
            {
                throw new InvalidOperationException("单次听写最多 5 分钟，请分段口述。");
            }
            if (captureError is not null)
            {
                throw new InvalidOperationException("麦克风中断，请检查输入设备后重试。", captureError);
            }
            if (session.Audio.Length < MinimumSamples * SampleBytes)
            {
                return string.Empty;
            }

            return await Task.Run(
                () => MandarinRecognizer.TranscribeAsync(ReadSamples(session.Audio), linked.Token),
                linked.Token);
        }
        finally
        {
            if (ReferenceEquals(current, session))
            {
                current = null;
            }
            session.Dispose();
        }
    }

    public void Cancel()
    {
        if (current is not { } session)
        {
            return;
        }

        current = null;
        session.Cancellation.Cancel();
        if (!session.Finishing)
        {
            _ = session.StopAndDiscardAsync();
        }
    }

    public void Dispose()
    {
        disposed = true;
        Cancel();
    }

    private static float[] ReadSamples(MemoryStream audio)
    {
        var bytes = audio.GetBuffer().AsSpan(0, checked((int)audio.Length));
        var samples = new float[bytes.Length / SampleBytes];
        for (var index = 0; index < samples.Length; index++)
        {
            samples[index] = BinaryPrimitives.ReadInt16LittleEndian(bytes[(index * SampleBytes)..]) / 32768f;
        }
        return samples;
    }

    private sealed class Session : IDisposable
    {
        private readonly WasapiRecorder recorder;
        private readonly TaskCompletionSource<Exception?> stopped = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private bool inputClosed;

        public MemoryStream Audio { get; } = new();
        public CancellationTokenSource Cancellation { get; } = new();
        public bool Finishing { get; set; }
        public bool OverLimit { get; private set; }

        public Session(WasapiRecorder recorder)
        {
            this.recorder = recorder;
            recorder.DataAvailable += Capture;
            recorder.RecordingStopped += RecordingStopped;
        }

        public async Task<Exception?> StopInputAsync()
        {
            recorder.StopRecording();
            var error = await stopped.Task;
            CloseInput();
            return error;
        }

        public async Task StopAndDiscardAsync()
        {
            try
            {
                await StopInputAsync();
            }
            finally
            {
                Dispose();
            }
        }

        private void Capture(ReadOnlySpan<byte> buffer, AudioClientBufferFlags flags, long devicePosition, long qpcPosition)
        {
            // WASAPI owns the packet. The only retained copy lives in the session's memory stream.
            if (Audio.Length + buffer.Length > MaximumBytes)
            {
                OverLimit = true;
                recorder.StopRecording();
                return;
            }
            Audio.Write(buffer);
        }

        private void RecordingStopped(object? sender, StoppedEventArgs args)
        {
            stopped.TrySetResult(args.Exception);
        }

        private void CloseInput()
        {
            if (inputClosed)
            {
                return;
            }

            inputClosed = true;
            recorder.DataAvailable -= Capture;
            recorder.RecordingStopped -= RecordingStopped;
            recorder.Dispose();
        }

        public void Dispose()
        {
            try
            {
                CloseInput();
            }
            finally
            {
                Audio.Dispose();
                Cancellation.Dispose();
            }
        }
    }
}
