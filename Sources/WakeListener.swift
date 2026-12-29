import AVFoundation
import Speech

/// An opt-in, foreground-only recognizer. Pre-wake audio and text never leave this session.
@MainActor
final class WakeListener {
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var task: SFSpeechRecognitionTask?
    private var silence: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var generation = UUID()
    private var lastText = ""
    private var heardWake = false
    private var failures = 0
    private var tapInstalled = false

    var activated: (() -> Void)?
    var submitted: ((String) -> Void)?
    var status: ((String) -> Void)?
    var unavailable: ((String) -> Void)?

    static func authorize() async -> Bool {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return false }
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        return permission == .authorized
    }

    var isListening: Bool { task != nil }
    var supportsLocalSpeech: Bool { recognizer?.supportsOnDeviceRecognition == true }

    func start() {
        guard !isListening else { return }
        failures = 0
        listen()
    }

    func stop() {
        generation = UUID()
        silence?.cancel()
        refresh?.cancel()
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        task?.cancel()
        task = nil
        heardWake = false
        lastText = ""
    }

    private func listen() {
        guard let recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            unavailable?("On-device speech recognition is unavailable. Use Talk to Spice.")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = ["Hey Spice"]
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            unavailable?("No microphone is available.")
            return
        }
        let session = UUID()
        generation = session
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        tapInstalled = true
        do { try engine.start() }
        catch {
            stop()
            unavailable?("Spice could not start the microphone.")
            return
        }
        status?("Waiting for “Hey Spice”")
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let phrase = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self, self.generation == session else { return }
                if let phrase { self.receive(phrase) }
                guard self.generation == session else { return }
                if final || failed {
                    if self.heardWake && !self.lastText.isEmpty { self.finish() }
                    else { self.restart(error: failed) }
                }
            }
        }
        refresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, let self, self.generation == session else { return }
            if self.heardWake && !self.lastText.isEmpty { self.finish() }
            else { self.restart(error: false) }
        }
    }

    private func receive(_ phrase: String) {
        guard let wake = phrase.range(of: #"(?i)\bhey[\s,]+spice\b"#, options: .regularExpression) else { return }
        if !heardWake {
            heardWake = true
            activated?()
        }
        let text = phrase[wake.upperBound...].trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        if text == lastText && silence != nil { return }
        lastText = text
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(text.isEmpty ? 7000 : 1650))
            guard !Task.isCancelled, let self else { return }
            if text.isEmpty { self.restart(error: false) }
            else { self.finish() }
        }
    }

    private func finish() {
        let command = lastText
        stop()
        submitted?(command)
    }

    private func restart(error: Bool) {
        failures = error ? failures + 1 : 0
        stop()
        if failures >= 3 {
            unavailable?("On-device listening stopped. Use Talk to Spice or turn on Hey Spice again.")
            return
        }
        listen()
    }
}
