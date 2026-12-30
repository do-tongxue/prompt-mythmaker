import Foundation
import Darwin

/// A single active rewrite. Cancellation and replacement discard any pending callback.
final class CodexTranslator {
    private static let cli = URL(fileURLWithPath: "/opt/homebrew/bin/codex")
    static let timeoutSeconds = 90
    static var available: Bool {
        FileManager.default.isExecutableFile(atPath: cli.path)
    }

    private enum Failure: LocalizedError {
        case missingCLI, invalidInput, failed, timedOut, invalidOutput

        var errorDescription: String? {
            switch self {
            case .missingCLI: return "找不到本机的 Codex 命令。"
            case .invalidInput: return "请输入要改写的内容。"
            case .failed: return "Codex 改写失败，请检查登录或网络状态。"
            case .timedOut: return "Codex 改写超时。"
            case .invalidOutput: return "Agent 没有返回可用的改写正文。"
            }
        }
    }

    private let lock = NSLock()
    private var active: Process?
    private let executable: URL

    private let additionalGuidance: String
    private let timeout: Int
    // nil preserves the dedicated Codex protocol. An empty array is a valid
    // generic stdin/stdout adapter with no arguments.
    private let standardArguments: [String]?

    init(executable: URL = CodexTranslator.cli, additionalGuidance: String = "",
         timeout: Int = CodexTranslator.timeoutSeconds, standardArguments: [String]? = nil) {
        self.standardArguments = standardArguments
        self.additionalGuidance = additionalGuidance
        self.timeout = timeout
        self.executable = executable
    }

    func start(_ input: String, completion: @escaping (Result<Translation, Error>) -> Void) {
        let process = Process()
        replaceActive(with: process)
        if RewritePolicy.isGreeting(input) {
            DispatchQueue.main.async { [weak self] in
                guard self?.finish(process) == true else { return }
                completion(.success(.unchanged(input)))
            }
            return
        }
        let deadline = DispatchTime.now() + .seconds(timeout)
        // Deliver the fallback at the deadline, even if the child takes longer to exit.
        DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self, weak process] in
            guard let self, let process, self.finish(process) else { return }
            DispatchQueue.global(qos: .userInitiated).async { Self.stop(process) }
            completion(.failure(Failure.timedOut))
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try self.translate(input, using: process) }
            DispatchQueue.main.async {
                guard self.finish(process) else { return }
                completion(DispatchTime.now() < deadline ? result : .failure(Failure.timedOut))
            }
        }
    }

    func cancel() {
        replaceActive(with: nil)
    }

    private func replaceActive(with next: Process?) {
        let old = lock.withLock {
            let previous = active
            active = next
            return previous
        }
        if let old { Self.stop(old) }
    }

    private func finish(_ process: Process) -> Bool {
        lock.withLock {
            guard active === process else { return false }
            active = nil
            return true
        }
    }

    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        // Homebrew's Node launcher normally forwards SIGTERM to the native CLI.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            guard process.isRunning else { return }
            let pid = process.processIdentifier
            guard pid > 1 else { return }
            kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
        }
    }

    private func translate(_ input: String, using process: Process) throws -> Translation {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw Failure.missingCLI }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.invalidInput }

        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let schemaURL = directory.appendingPathComponent("schema.json")
        let resultURL = directory.appendingPathComponent("result.json")
        let instructionsURL = directory.appendingPathComponent("rewrite-instructions.txt")
        let stdin = Pipe()
        let writer = stdin.fileHandleForWriting
        // A cancelled CLI may close the pipe while a long prompt is still being written.
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw Failure.failed }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let source = try encoder.encode(["input": text])
        let prompt: Data
        let instructionsPath = String(decoding: try encoder.encode(instructionsURL.path), as: UTF8.self)
        process.executableURL = executable
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment.filter { key, _ in
            ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "HTTPS_PROXY", "HTTP_PROXY",
             "NO_PROXY", "ALL_PROXY", "https_proxy", "http_proxy", "no_proxy", "all_proxy"].contains(key)
        }
        environment["PATH"] = "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment
        var capture: FileHandle?
        defer { try? capture?.close() }
        guard !ReferenceLibrary.guidance.isEmpty else { throw Failure.failed }
        let guidance = ReferenceLibrary.guidance + additionalGuidance
        if let fixed = standardArguments {
            // No prompt interpolation into arguments or shell, and no CLI-specific
            // flags or file discovery for other agents.
            process.arguments = fixed
            let instruction = guidance + "\n如仅支持纯文本，请只返回可复制的正文，不加标题、参考或解释。\n待改写的原话"
            prompt = Data((instruction + "\n").utf8) + source + Data([10])
            guard files.createFile(atPath:resultURL.path,contents:nil,attributes:[.posixPermissions:0o600]) else {throw Failure.failed}
            capture = try FileHandle(forWritingTo:resultURL)
            process.standardOutput = capture
            environment["PATH"] = executable.deletingLastPathComponent().path + ":/usr/local/bin:" + (environment["PATH"] ?? "")
            process.environment = environment
        } else {
            prompt = source
            try guidance.write(to: instructionsURL, atomically: false, encoding: .utf8)
            let schema: [String: Any] = [
                "type": "object",
                "properties": [
                    "disposition": ["type": "string", "enum": ["rewritten", "clarification", "unchanged"]],
                    "body": ["type": "string"],
                    "references": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "id": ["type": "string", "enum": ReferenceLibrary.methods.map(\.id)],
                                "excerpt": ["type": "string"],
                                "application": ["type": "string"]
                            ],
                            "required": ["id", "excerpt", "application"],
                            "additionalProperties": false
                        ]
                    ]
                ],
                "required": ["disposition", "body", "references"],
                "additionalProperties": false
            ]
            try JSONSerialization.data(withJSONObject: schema).write(to: schemaURL)

            var arguments = [
                "exec", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check",
                "--sandbox", "read-only", "--disable", "shell_tool", "--disable", "plugins",
                "--disable", "apps", "--disable", "browser_use", "--disable", "computer_use",
                "--disable", "multi_agent", "--disable", "image_generation", "--disable", "view_image",
                "--disable", "unified_exec", "--enable", "skip_host_skill_discovery",
                "-c", "project_doc_max_bytes=0", "-c", "web_search=\"disabled\"",
                "-c", "model_instructions_file=\(instructionsPath)",
                "-c", "model_reasoning_effort=\"low\""
            ]
            // Use the installed CLI's bundled catalog to avoid refreshing models before each rewrite.
            if let catalog = Bundle.main.url(forResource: "CodexModels", withExtension: "json") {
                let path = String(decoding: try encoder.encode(catalog.path), as: UTF8.self)
                arguments += ["-c", "model_catalog_json=\(path)"]
            }
            process.arguments = arguments + ["--output-schema", schemaURL.path, "--output-last-message", resultURL.path, "-"]
            process.standardOutput = FileHandle.nullDevice
        }
        process.standardInput = stdin
        process.standardError = FileHandle.nullDevice

        guard lock.withLock({ active === process }) else { throw CancellationError() }
        try process.run()
        guard lock.withLock({ active === process }) else {
            Self.stop(process)
            process.waitUntilExit()
            throw CancellationError()
        }

        do {
            try writer.write(contentsOf: prompt)
            try writer.close()
        } catch {
            Self.stop(process)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.failed }
        if let file = capture {
            try file.close()
            capture = nil
        }
        guard let size = (try files.attributesOfItem(atPath: resultURL.path)[.size]) as? NSNumber,
              size.intValue <= 262144 else { throw Failure.invalidOutput }
        return try Self.decode(Data(contentsOf: resultURL), for: input, plain: standardArguments != nil)
    }

    static func decode(_ data: Data, for input: String, plain: Bool = false) throws -> Translation {
        let trim = CharacterSet.whitespacesAndNewlines
        guard let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: trim) else {
            throw Failure.invalidOutput
        }
        var body = text
        var status = TranslationDisposition.rewritten
        var citations = [Any]()
        if let packet = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            guard let flag = packet["disposition"] as? String, let kind = TranslationDisposition(rawValue: flag)
            else { throw Failure.invalidOutput }
            if kind == .unchanged { return .unchanged(input) }
            status = kind
            body = (packet["body"] as? String ?? "").trimmingCharacters(in: trim)
            citations = packet["references"] as? [Any] ?? []
        } else {
            guard plain, !text.hasPrefix("{"), !text.hasPrefix("["), !text.hasPrefix("```"),
                  !text.lowercased().hasPrefix("error:") else { throw Failure.invalidOutput }
        }
        guard !body.isEmpty, !body.contains("\u{1b}") else { throw Failure.invalidOutput }
        if body == input.trimmingCharacters(in: trim) { return .unchanged(input) }
        if status == .clarification {
            return Translation(title: "需要补充", body: body, referenceIDs: [], disposition: status, fromAgent: true)
        }
        var ids = [String]()
        var notes = [String: String]()
        for case let row as [String: Any] in citations {
            guard let id = row["id"] as? String, notes[id] == nil,
                  ReferenceLibrary.methods.contains(where: { $0.id == id }),
                  let excerpt = (row["excerpt"] as? String)?.trimmingCharacters(in: trim),
                  !excerpt.isEmpty, body.contains(excerpt),
                  let application = (row["application"] as? String)?.trimmingCharacters(in: trim),
                  !application.isEmpty else { continue }
            ids.append(id)
            notes[id] = "「\(excerpt)」\n\(application)"
        }
        return Translation(title: "联网改写", body: body, referenceIDs: ids,
                           referenceApplications: notes.isEmpty ? nil : notes, fromAgent: true)
    }
}
