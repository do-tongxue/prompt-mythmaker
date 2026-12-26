import AVFoundation
import Speech

/// UI state belongs to the main queue. A separate serial queue owns the microphone.
final class Dictation {
    private let audio = DispatchQueue(label: "potato.dictation.audio", qos: .userInitiated)
    private var current: Capture?
    private let empty = "没有听清，请再说一次，或使用系统听写。"

    // Decoder loops can also reach the final result. Keep the editor intact if
    // the same opening phrase restarts repeatedly without a sentence boundary.
    static func hasRepeatedFalseStarts(_ transcript: String) -> Bool {
        let phrase = transcript.prefix(5)
        guard phrase.count == 5, phrase.allSatisfy(\.isLetter) else { return false }
        let head = String(transcript.prefix { !"。！？!?；;\n".contains($0) }.prefix(80))
        let portions = head.components(separatedBy: String(phrase))
        return portions.count >= 5 && portions.dropFirst().dropLast().allSatisfy { $0.count <= 14 }
    }

    func start(onText: @escaping (String) -> Void, onFinish: @escaping (String?) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.start(onText: onText, onFinish: onFinish) }
            return
        }
        cancel()
        let capture = Capture(onText, onFinish)
        current = capture
        SFSpeechRecognizer.requestAuthorization { [weak self, weak capture] status in
            DispatchQueue.main.async {
                guard let self, let capture, self.current === capture else { return }
                guard status == .authorized else {
                    return self.finish(capture, "未获语音识别权限，可改用系统听写。")
                }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self, weak capture] allowed in
                    DispatchQueue.main.async {
                        guard let self, let capture, self.current === capture else { return }
                        guard allowed else { return self.finish(capture, "未获麦克风权限，可改用系统听写。") }
                        self.begin(capture)
                    }
                }
            }
        }
    }

    private func begin(_ capture: Capture) {
        capture.started = true
        audio.async { [weak self] in
            capture.listen { [weak self, weak capture] text, final, error in
                DispatchQueue.main.async {
                    guard let self, let capture, self.current === capture else { return }
                    if final, let text, !text.isEmpty {
                        guard !Self.hasRepeatedFalseStarts(text) else {
                            self.finish(capture, "识别结果出现了重复，请再说一次。")
                            return
                        }
                        capture.text = text
                        capture.onText(text)
                    }
                    if final || error != nil {
                        let message = capture.text.isEmpty ? (error ?? self.empty) : (capture.stopping ? nil : error)
                        self.finish(capture, message)
                    }
                }
            }
        }
    }

    func stop() {
        guard Thread.isMainThread else { DispatchQueue.main.async { self.stop() }; return }
        guard let capture = current, !capture.stopping else { return }
        guard capture.started else { return finish(capture, nil) }
        capture.stopping = true
        audio.async { capture.endAudio() }
        // On-device recognition can take a moment to finalize after audio ends.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak capture] in
            guard let self, let capture else { return }
            self.finish(capture, capture.text.isEmpty ? self.empty : nil)
        }
    }

    func cancel() {
        guard Thread.isMainThread else { DispatchQueue.main.async { self.cancel() }; return }
        guard let capture = current else { return }
        current = nil
        audio.async { capture.close() }
    }

    private func finish(_ capture: Capture, _ message: String?) {
        guard current === capture else { return }
        cancel()
        capture.onFinish(message)
    }

    deinit {
        if let capture = current { audio.async { capture.close() } }
    }

    private final class Capture {
        let onText: (String) -> Void
        let onFinish: (String?) -> Void
        var started = false
        var stopping = false
        var text = ""

        init(_ onText: @escaping (String) -> Void, _ onFinish: @escaping (String?) -> Void) {
            self.onText = onText
            self.onFinish = onFinish
        }

        private var engine: AVAudioEngine?
        private var recognizer: SFSpeechRecognizer?
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var task: SFSpeechRecognitionTask?

        func listen(_ report: @escaping (String?, Bool, String?) -> Void) {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
                  recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
                return report(nil, true, "本机中文识别暂不可用，可改用系统听写。")
            }
            guard AVCaptureDevice.default(for: .audio) != nil else {
                return report(nil, true, "未找到麦克风，请检查音频输入设备。")
            }
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let hardware = input.inputFormat(forBus: 0)
            let output = input.outputFormat(forBus: 0)
            guard hardware.sampleRate > 0, hardware.channelCount > 0,
                  output.sampleRate > 0, output.channelCount > 0 else {
                return report(nil, true, "麦克风不可用，请检查音频输入设备。")
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            // Some on-device models emit repeated, unstable hypotheses during recording.
            // Insert the finalized utterance once, at the original cursor or selection.
            request.shouldReportPartialResults = false
            request.taskHint = .dictation
            request.addsPunctuation = true
            self.engine = engine
            self.recognizer = recognizer
            self.request = request
            input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
                request.append(buffer)
            }
            task = recognizer.recognitionTask(with: request) { result, error in
                let text = result?.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                report(text, result?.isFinal == true, error == nil ? nil : "本机未能完成识别，请再说一次或使用系统听写。")
            }
            do {
                engine.prepare()
                try engine.start()
            } catch {
                report(nil, true, "无法启动麦克风，请检查音频输入设备。")
                close()
            }
        }

        func endAudio() {
            guard let engine else { return }
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            request?.endAudio()
            self.engine = nil
        }

        func close() {
            endAudio()
            task?.cancel()
            task = nil
            request = nil
            recognizer = nil
        }
    }
}
