import Foundation

/// Installed locally. Resolving a CLI never launches it or authorizes a request.
struct AgentConfiguration: Codable, Equatable {
    enum Kind: String, Codable { case codex, standard }
    let kind: Kind
    let path: String
    let arguments: [String]

    var name:String { kind == .codex ? "Codex" : "Agent" }
    var available:Bool {
        var directory: ObjCBool = false
        return path.hasPrefix("/") && FileManager.default.fileExists(atPath:path,isDirectory:&directory)
            && !directory.boolValue && FileManager.default.isExecutableFile(atPath:path)
    }
    var validArguments:Bool {
        !arguments.contains { arg in
            arg.contains("\0") || arg.range(of:#"(?i)(?:^|[-_])(?:api[-_]?key|auth[-_]?token|password|secret)(?:=|\s|$)|^Bearer\s+|^sk-\w{10,}"#,options:.regularExpression) != nil
        }
    }
    /// Only the packaged instructions are copied, never input, preferences or credentials.
    static let setupPrompt = Bundle.main.url(forResource:"联网配置提示词",withExtension:"txt")
        .flatMap {try? String(contentsOf:$0,encoding:.utf8)}
        .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }

    static var installationFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PixelPotato/agent.json")
    }

    static let codexLocations = [
        "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
        NSHomeDirectory()+"/.local/bin/codex",
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
    ]

    // A broken explicit selection must never forward text to some other provider.
    static func installed(file: URL = installationFile, defaults: UserDefaults = .standard,
                          candidates: [String] = codexLocations) -> Self? {
        let data: Data?
        if FileManager.default.fileExists(atPath:file.path) {
            guard let bytes = try? Data(contentsOf:file) else { return nil }
            data = bytes
        } else {
            data = defaults.data(forKey:"translation.agent.v1")
        }
        if let data {
            guard let value = try? JSONDecoder().decode(Self.self,from:data),
                  value.available, value.validArguments,
                  value.kind == .standard || value.arguments.isEmpty else {return nil}
            return value
        }
        return candidates.lazy.map { Self(kind:.codex,path:$0,arguments:[]) }.first(where:{ $0.available })
    }

    func translator(guidance:String = "", timeout:Int = CodexTranslator.timeoutSeconds) -> CodexTranslator? {
        guard available, validArguments else {return nil}
        return CodexTranslator(executable:URL(fileURLWithPath:path),
             additionalGuidance:guidance.isEmpty ? "" : "\n\n改写指导\n"+guidance, timeout:timeout,
             standardArguments:kind == .standard ? arguments : nil)
    }
}
