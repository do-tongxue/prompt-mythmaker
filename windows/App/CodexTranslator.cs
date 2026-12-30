using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using PromptMythmaker.Core;

namespace PromptMythmaker.App;

internal static class CodexTranslator
{
    internal static readonly TimeSpan Timeout = TimeSpan.FromSeconds(90);
    private static readonly UTF8Encoding Utf8 = new(false);
    private static readonly JsonSerializerOptions ResultFormat = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
    };

    private static readonly string[] EnvironmentNames =
    [
        "SystemRoot", "windir", "SystemDrive", "ProgramData", "ProgramFiles",
        "ProgramFiles(x86)", "CommonProgramFiles", "USERPROFILE", "USERNAME",
        "HOMEDRIVE", "HOMEPATH", "APPDATA", "LOCALAPPDATA", "TEMP", "TMP",
        "PATH", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "ALL_PROXY",
    ];

    public static string? FindExecutable()
    {
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (local.Length != 0)
        {
            var standard = Path.Combine(local, "Programs", "OpenAI", "Codex", "bin", "codex.exe");
            if (File.Exists(standard)) return standard;
        }

        var target = System.Runtime.InteropServices.RuntimeInformation.OSArchitecture ==
            System.Runtime.InteropServices.Architecture.Arm64 ? "arm64" : "x64";
        var triple = target == "arm64" ? "aarch64-pc-windows-msvc" : "x86_64-pc-windows-msvc";
        var path = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var entry in path.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            var directory = entry.Trim().Trim('"');
            if (!Path.IsPathFullyQualified(directory)) continue;
            var executable = Path.Combine(directory, "codex.exe");
            if (File.Exists(executable)) return executable;

            // npm puts a command shim on PATH. Launch the native executable directly.
            foreach (var modules in new[] { Path.Combine(directory, "node_modules"), directory })
            {
                var codex = Path.Combine(modules, "@openai", "codex");
                var vendor = Path.Combine(codex, "node_modules", "@openai", $"codex-win32-{target}", "vendor", triple);
                foreach (var file in new[]
                {
                    Path.Combine(vendor, "bin", "codex.exe"),
                    Path.Combine(vendor, "codex", "codex.exe"),
                    Path.Combine(codex, "vendor", triple, "codex", "codex.exe"),
                })
                {
                    if (File.Exists(file)) return file;
                }
            }
        }
        return null;
    }

    // The shared setup instructions are static. Never copy a user's prompt or settings with them.
    internal static string SetupPrompt()
    {
        using var resource = typeof(CodexTranslator).Assembly.GetManifestResourceStream("PixelPotato.AgentSetup.txt");
        if (resource is null) return "";
        using var reader = new StreamReader(resource, Encoding.UTF8);
        return reader.ReadToEnd().Trim();
    }

    // Resolve on selection, without starting a process. Never replace a broken explicit choice.
    internal sealed record Connection(string Kind, string Path, string[] Arguments)
    {
        internal string Name => Kind == "codex" ? "Codex" : "Agent";
    }

    internal static Connection? Installed(string? file = null, Func<string?>? find = null)
    {
        file ??= Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "PixelPotato", "agent.json");
        if (!File.Exists(file))
        {
            var exe = (find ?? FindExecutable)();
            return exe is not null && File.Exists(exe) ? new Connection("codex", exe, []) : null;
        }
        try
        {
            var c = JsonSerializer.Deserialize<Connection>(File.ReadAllText(file), ResultFormat);
            if (c is null || c.Kind is not ("codex" or "standard") || string.IsNullOrWhiteSpace(c.Path)
                || !Path.IsPathFullyQualified(c.Path) || !File.Exists(c.Path) || c.Arguments is null
                || (c.Kind == "codex" && c.Arguments.Length > 0)
                || (OperatingSystem.IsWindows() && !c.Path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                || c.Arguments.Any(arg => arg is null || arg.Contains('\0') ||
                    System.Text.RegularExpressions.Regex.IsMatch(arg, @"(?i)(?:^|[-_])(?:api[-_]?key|auth[-_]?token|password|secret)(?:=|\s|$)|^Bearer\s+|^sk-\w{10,}")))
                return null;
            return c;
        }
        catch (Exception ex) when (ex is JsonException or IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    public static Task<Translation> TranslateAsync(string input, CancellationToken cancellationToken, Connection? agent = null)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (RewritePolicy.IsGreeting(input)) return Task.FromResult(Translation.Unchanged(input));
        agent ??= Installed() ?? throw new InvalidOperationException("未找到本机 Agent。");
        return RunAsync(agent.Path, input, Timeout, cancellationToken, agent.Kind == "standard" ? agent.Arguments : null);
    }

    internal static async Task<Translation> RunAsync(
        string executable, string input, TimeSpan timeout, CancellationToken cancellationToken,
        string[]? standardArguments = null)
    {
        if (string.IsNullOrWhiteSpace(input)) throw new ArgumentException("请输入要改写的内容。", nameof(input));
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(timeout);
        var token = deadline.Token;
        var directory = Directory.CreateTempSubdirectory("prompt-mythmaker-");
        try
        {
            var schemaPath = Path.Combine(directory.FullName, "schema.json");
            var instructionsPath = Path.Combine(directory.FullName, "instructions.txt");
            var responsePath = Path.Combine(directory.FullName, "response.json");
            using var process = new Process { StartInfo = CreateStartInfo(executable, directory.FullName) };
            var standard = standardArguments is not null;
            if (standardArguments is not null)
            {
                foreach (var arg in standardArguments) process.StartInfo.ArgumentList.Add(arg);
            }
            else
            {
                await File.WriteAllTextAsync(schemaPath, CreateSchema(), Utf8, token).ConfigureAwait(false);
                await File.WriteAllTextAsync(instructionsPath, ReferenceLibrary.Guidance, Utf8, token).ConfigureAwait(false);

                foreach (var argument in new[]
                {
                    "-a", "never", "exec", "--ephemeral", "--ignore-user-config", "--ignore-rules",
                    "--skip-git-repo-check", "--sandbox", "read-only",
                    "--disable", "shell_tool", "--disable", "unified_exec",
                    "--disable", "plugins", "--disable", "hooks", "--disable", "apps",
                    "--disable", "browser_use", "--disable", "computer_use", "--disable", "view_image",
                    "--disable", "image_generation", "--disable", "multi_agent", "--disable", "multi_agent_v2",
                    "--enable", "skip_host_skill_discovery", "-c", "project_doc_max_bytes=0",
                    "-c", "web_search=\"disabled\"", "-c", "model_reasoning_effort=\"low\"",
                    "-c", "model_instructions_file=" + TomlString(instructionsPath),
                    "--output-schema", schemaPath, "--output-last-message", responsePath, "-",
                }) process.StartInfo.ArgumentList.Add(argument);
            }

            token.ThrowIfCancellationRequested();
            if (!process.Start()) throw new InvalidOperationException("无法启动本机 Agent。");
            using var stop = token.Register(() => Stop(process));
            try
            {
                using var output = standard ? new MemoryStream() : null;
                await Task.WhenAll(
                    standard ? CaptureAsync(process.StandardOutput.BaseStream, output!, token)
                             : process.StandardOutput.BaseStream.CopyToAsync(Stream.Null, token),
                    process.StandardError.BaseStream.CopyToAsync(Stream.Null, token),
                    WritePromptAsync(process, input, token, standard),
                    process.WaitForExitAsync(token)).ConfigureAwait(false);
                token.ThrowIfCancellationRequested();
                if (standard && process.ExitCode == 0)
                {
                    var body = new UTF8Encoding(false, true).GetString(output!.ToArray()).Trim();
                    if (body.StartsWith('{')) return Decode(body, input);
                    var result = new Translation("联网翻译", body, [], fromAgent: true);
                    if (body.Length == 0 || body.Contains((char)27) || body.StartsWith("ERROR:", StringComparison.OrdinalIgnoreCase)
                        || body.StartsWith("```") || body.StartsWith('['))
                        throw new InvalidOperationException("Agent 未返回有效正文。");
                    return body == input.Trim() ? Translation.Unchanged(input) : result;
                }
                var response = new FileInfo(responsePath);
                if (process.ExitCode != 0 || !response.Exists || response.Length > 256 * 1024)
                    throw new InvalidOperationException("Codex 改写失败，请检查登录或网络状态。");
                return Decode(await File.ReadAllTextAsync(responsePath, Utf8, token).ConfigureAwait(false), input);
            }
            finally
            {
                Stop(process);
            }
        }
        catch (Exception) when (deadline.IsCancellationRequested && !cancellationToken.IsCancellationRequested)
        {
            throw new TimeoutException("联网翻译超时。");
        }
        catch (Exception) when (cancellationToken.IsCancellationRequested)
        {
            throw new OperationCanceledException(cancellationToken);
        }
        finally
        {
            try { directory.Delete(recursive: true); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private static ProcessStartInfo CreateStartInfo(string executable, string workingDirectory)
    {
        var info = new ProcessStartInfo(executable)
        {
            WorkingDirectory = workingDirectory,
            CreateNoWindow = true,
            UseShellExecute = false,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardInputEncoding = Utf8,
        };
        info.Environment.Clear();
        foreach (var name in EnvironmentNames)
            if (Environment.GetEnvironmentVariable(name) is { } value) info.Environment[name] = value;
        return info;
    }

    private static async Task CaptureAsync(Stream source, MemoryStream output, CancellationToken token)
    {
        var buffer = new byte[8192];
        int count;
        while ((count = await source.ReadAsync(buffer, token)) > 0)
        {
            if (output.Length + count <= 256 * 1024) output.Write(buffer, 0, count);
            else output.SetLength(256 * 1024 + 1);
        }
        if (output.Length > 256 * 1024) throw new InvalidOperationException("Agent 输出太长。");
    }

    private static async Task WritePromptAsync(Process process, string input, CancellationToken token, bool standard)
    {
        using var stdin = process.StandardInput;
        try
        {
            var prompt = JsonSerializer.Serialize(new { input = input.Trim() });
            if (standard)
                prompt = ReferenceLibrary.Guidance
                    + "\n如仅支持纯文本，请只返回可复制的正文，不加标题、参考或解释。\n待改写的原话\n" + prompt;
            await stdin.WriteAsync(prompt.AsMemory(), token).ConfigureAwait(false);
            await stdin.FlushAsync(token).ConfigureAwait(false);
        }
        catch (IOException)
        {
            Stop(process);
            throw new InvalidOperationException("Codex 改写失败，请检查 CLI 是否可用。");
        }
    }

    private static void Stop(Process process)
    {
        try { if (!process.HasExited) process.Kill(entireProcessTree: true); }
        catch (InvalidOperationException) { }
        catch (System.ComponentModel.Win32Exception) { }
    }

    private static string TomlString(string path) => "\"" + path.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";

    private static string CreateSchema() => $$$"""
        {
          "type":"object", "additionalProperties":false,
          "required":["disposition","body","references"],
          "properties":{
            "disposition":{"type":"string","enum":["rewritten","clarification","unchanged"]},
            "body":{"type":"string"},
            "references":{"type":"array","items":{
              "type":"object","additionalProperties":false,"required":["id","excerpt","application"],
              "properties":{
                "id":{"type":"string","enum":{{{JsonSerializer.Serialize(ReferenceLibrary.Methods.Select(reference => reference.Id))}}}},
                "excerpt":{"type":"string"},"application":{"type":"string"}
              }
            }}
          }
        }
        """;

    internal static Translation Decode(string json, string input)
    {
        static InvalidOperationException InvalidOutput() => new("Agent 没有返回可用的改写正文。");
        static string? Field(JsonElement item, string name) =>
            item.ValueKind == JsonValueKind.Object && item.TryGetProperty(name, out var value)
            && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

        JsonDocument doc;
        try { doc = JsonDocument.Parse(json); }
        catch (JsonException) { throw InvalidOutput(); }
        using var response = doc;
        var packet = doc.RootElement;
        var disposition = Field(packet, "disposition");
        if (disposition == "unchanged") return Translation.Unchanged(input);
        var body = Field(packet, "body")?.Trim();
        if (string.IsNullOrEmpty(body) || body.Contains((char)27) ||
            disposition is not ("rewritten" or "clarification")) throw InvalidOutput();
        if (body == input.Trim()) return Translation.Unchanged(input);
        if (disposition == "clarification")
            return new Translation("需要补充", body, [], disposition: Disposition.Clarification, fromAgent: true);

        var ids = new List<string>();
        var notes = new Dictionary<string, string>(StringComparer.Ordinal);
        if (packet.TryGetProperty("references", out var citations) && citations.ValueKind == JsonValueKind.Array)
        {
            foreach (var citation in citations.EnumerateArray())
            {
                var id = Field(citation, "id");
                var excerpt = Field(citation, "excerpt")?.Trim();
                var application = Field(citation, "application")?.Trim();
                if (id is null || !ReferenceLibrary.Methods.Any(reference => reference.Id == id) ||
                    string.IsNullOrEmpty(excerpt) || !body.Contains(excerpt, StringComparison.Ordinal) ||
                    string.IsNullOrEmpty(application) || !notes.TryAdd(id, $"「{excerpt}」\n{application}")) continue;
                ids.Add(id);
            }
        }
        return new Translation("联网改写", body, ids, notes.Count == 0 ? null : notes, fromAgent: true);
    }
}
