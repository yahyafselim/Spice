import AppKit
import AVFoundation
import WebKit

enum LocalVoice {
    private static let workerProcess = VoiceWorker()

    static func speak(_ text: String, voice: String) throws -> Data {
        guard ["af_bella", "af_heart", "am_michael", "am_adam"].contains(voice) else {
            throw SpiceError("Choose an installed Kokoro voice.")
        }
        return try render("speak", text: text, input: nil, option: voice)
    }

    static func transcribe(_ input: URL) throws -> String {
        let data = try render("transcribe", text: nil, input: input, option: "")
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func render(_ action: String, text: String?, input: URL?, option: String) throws -> Data {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("spice-voice-" + UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }
        let source = input ?? folder.appendingPathComponent("reply.txt")
        let destination = folder.appendingPathComponent("output")
        let worker = Bundle.main.resourceURL!.appendingPathComponent("voice.py")
        if let text { try text.write(to: source, atomically: true, encoding: .utf8) }
        let python = voicePython
        guard manager.isExecutableFile(atPath: python.path) else {
            throw SpiceError("Set up local voice with setup-voice.sh.")
        }
        let marker = folder.appendingPathComponent("finished")
        let request = try JSONEncoder().encode([action, source.path, destination.path, option, marker.path])
        let started = Date()
        try workerProcess.run(python: python, script: worker, request: request, marker: marker)
        guard (try? Data(contentsOf: marker).isEmpty) == true,
              let data = try? Data(contentsOf: destination), data.count < 6_000_000 else {
            throw SpiceError(action == "speak" ? "Kokoro could not render audio." : "Whisper could not transcribe this recording.")
        }
        NSLog("Spice voice %@ completed in %.2fs", action, Date().timeIntervalSince(started))
        return data
    }
}

private final class VoiceWorker: @unchecked Sendable {
    // The lock serializes request delivery and process replacement.
    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?

    func run(python: URL, script: URL, request: Data, marker: URL) throws {
        try lock.withLock {
            let deadline = ContinuousClock.now + .seconds(90)
            for _ in 0..<2 {
                if process?.isRunning != true {
                    try? input?.close()
                    let pipe = Pipe()
                    let child = Process()
                    child.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
                    child.arguments = ["-p", "(version 1)(allow default)(deny network*)",
                                       python.path, "-I", "-B", script.path, "--worker"]
                    child.standardInput = pipe
                    child.standardOutput = FileHandle.nullDevice
                    child.standardError = FileHandle.nullDevice
                    try child.run()
                    process = child
                    input = pipe.fileHandleForWriting
                }
                var line = request
                line.append(10)
                do {
                    try input?.write(contentsOf: line)
                } catch {
                    if let process, process.isRunning { process.terminate() }
                    process = nil
                    continue
                }
                while process?.isRunning == true && ContinuousClock.now < deadline {
                    if FileManager.default.fileExists(atPath: marker.path) { return }
                    Thread.sleep(forTimeInterval: 0.03)
                }
                if FileManager.default.fileExists(atPath: marker.path) { return }
                if let process, process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                    break
                }
            }
            throw SpiceError("The local voice worker did not finish.")
        }
    }
}

@MainActor
final class Studio: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var view: WKWebView?
    private var running: Task<Void, Never>?
    private var recorder: AVAudioRecorder?
    private var recordTimer: Task<Void, Never>?
    private var awaitingMicrophone = false
    private let wake = WakeListener()
    private var wakeEnabled = false
    private var backgroundWake = false
    private lazy var listeningOrb = ListeningOrb()
    private var wakeAuthorized = false
    private var wakePermission: Task<Void, Never>?
    private let searchService = SearchService()
    private var editReviews: [String: EditReview] = [:]
    private var researchLinks: [String: URL] = [:]
    private let agent = CodingAgent()
    private let defaults = UserDefaults.standard
    private let root = spiceRoot
    private let vault = Prescience.current
    private var workspace: URL {
        defaults.string(forKey: "workspacePath").map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("workspace")
    }
    private var weights: URL {
        defaults.string(forKey: "spiceEverydayWeights").map { URL(fileURLWithPath: $0) } ?? defaultWeights
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        wake.activated = { [weak self] in
            guard let self else { return }
            if self.backgroundWake { self.listeningOrb.show() }
            self.send("wakeCapture")
        }
        wake.submitted = { [weak self] text in
            self?.listeningOrb.hide()
            self?.send("wakeTranscript", text)
        }
        wake.status = { [weak self] text in
            self?.listeningOrb.hide()
            self?.send("wakeStatus", text)
        }
        wake.unavailable = { [weak self] text in
            self?.wakeEnabled = false
            self?.backgroundWake = false
            self?.listeningOrb.hide()
            self?.send("wakeOff", text)
        }
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(self, name: "spice")
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        let shell = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 800),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        shell.title = "Spice Studio"
        shell.isReleasedWhenClosed = false
        shell.contentMinSize = NSSize(width: 400, height: 360)
        shell.contentView = web
        shell.delegate = self
        window = shell
        view = web
        let assets = Bundle.main.resourceURL!.appendingPathComponent("Studio", isDirectory: true)
        web.loadFileURL(assets.appendingPathComponent("index.html"), allowingReadAccessTo: assets)
        shell.center()
        shell.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(backgroundWake && wakeEnabled && wakeAuthorized)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window?.isVisible != true || window?.isMiniaturized == true {
            window?.deminiaturize(nil)
            window?.makeKeyAndOrderFront(nil)
        }
        return true
    }
    func applicationDidResignActive(_ notification: Notification) {
        if wakeEnabled && !backgroundWake {
            wake.stop()
            listeningOrb.hide()
            send("wakeStatus", "Hey Spice paused while Studio is in the background.")
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        send("resumeWake")
    }

    func applicationWillTerminate(_ notification: Notification) {
        wakePermission?.cancel()
        listeningOrb.hide()
        wake.stop()
        running?.cancel()
        searchService.stop()
        recordTimer?.cancel()
        if let recorder {
            recorder.stop()
            try? FileManager.default.removeItem(at: recorder.url)
        }
        agent.model.stop()
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "spice")
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url {
            let page = Bundle.main.resourceURL!.appendingPathComponent("Studio/index.html")
            if url.isFileURL, url.standardizedFileURL.path == page.standardizedFileURL.path {
                decisionHandler(.allow)
                return
            }
            if url.scheme == "obsidian", url.host == "open",
               let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "path" })?.value,
               let note = vault.notes.values.first(where: { $0.path == path }) {
                openPrescienceItem(note)
            }
        }
        decisionHandler(.cancel)
    }

    private func openPrescienceItem(_ item: URL) {
        let workspace = NSWorkspace.shared
        if let app = workspace.urlForApplication(withBundleIdentifier: "md.obsidian"),
           let link = Prescience.obsidianLink(to: item) {
            workspace.open([link], withApplicationAt: app, configuration: .init()) { [weak self] _, error in
                guard error != nil else { return }
                Task { @MainActor in self?.openPrescienceFallback(item) }
            }
        } else {
            openPrescienceFallback(item)
        }
    }

    private func openPrescienceFallback(_ item: URL) {
        let workspace = NSWorkspace.shared
        let opened: Bool
        if item == vault.root {
            opened = workspace.selectFile(nil, inFileViewerRootedAtPath: item.path)
        } else {
            opened = workspace.open(item)
        }
        if !opened { send("failure", "Could not open “\(item.lastPathComponent)”.") }
    }

    private func send(_ event: String, _ text: String = "", _ detail: [String: Any] = [:]) {
        guard let view else { return }
        view.callAsyncJavaScript("window.spiceReceive(payload)", arguments: ["payload": detail.merging(["event": event, "text": text]) { _, rhs in rhs }],
                                 in: nil, in: .page, completionHandler: nil)
    }

    private func refreshVault() { send("vault", "", ["graph": vault.graph()]) }

    private func sendReview(_ id: String, _ review: EditReview, includeDiffs: Bool = false, message: String = "") {
        let files = review.paths.map { path -> [String: Any] in
            var file: [String: Any] = ["path": path, "status": review.status(path)]
            if includeDiffs { file["diff"] = review.differences(path) }
            return file
        }
        var payload: [String: Any] = ["id": id, "files": files, "canUndo": review.canUndo]
        if includeDiffs { payload["checks"] = review.checks }
        send(includeDiffs ? "editReview" : "editReviewStatus", message, payload)
    }

    private func undoTurn(_ id: String) {
        guard running == nil, recorder == nil, !awaitingMicrophone,
              var review = editReviews[id], review.workspace.root == Workspace(workspace).root else { return }
        let undone = review.undo()
        editReviews[id] = review
        if !undone.isEmpty { agent.recordUndo(undone) }
        let message = undone.isEmpty ? "No files were restored." : "Restored or removed \(undone.count) file(s)."
        sendReview(id, review, message: message)
    }

    private func choose(_ model: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = model ? weights.deletingLastPathComponent() : workspace
        if panel.runModal() == .OK, let url = panel.url {
            if model && !FileManager.default.fileExists(atPath: url.appendingPathComponent("config.json").path) {
                send("notice", "Choose a local MLX model folder containing config.json.")
                return
            }
            defaults.set(url.path, forKey: model ? "spiceEverydayWeights" : "workspacePath")
            agent.reset()
            editReviews.removeAll()
            if model { agent.model.stop() }
            send(model ? "selection" : "workspace", url.lastPathComponent)
            send("clear")
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }
        switch action {
        case "ready":
            send("workspace", workspace.lastPathComponent)
            send("selection", weights.lastPathComponent)
            refreshVault()
        case "refresh": refreshVault()
        case "refreshEditReview":
            if let id = body["id"] as? String, let review = editReviews[id] { sendReview(id, review) }
        case "undoTurn":
            if let id = body["id"] as? String { undoTurn(id) }
        case "researchSource":
            if let id = body["id"] as? String, let url = researchLinks[id] { NSWorkspace.shared.open(url) }
        case "openVault": openPrescienceItem(vault.root)
        case "wake":
            setWakeEnabled(body["enabled"] as? Bool == true)
        case "backgroundWake":
            backgroundWake = wakeEnabled && body["enabled"] as? Bool == true
            if !backgroundWake && !NSApp.isActive {
                wake.stop()
                listeningOrb.hide()
            } else {
                resumeWake()
            }
        case "resumeWake":
            resumeWake()
        case "pauseWake":
            wake.stop()
            listeningOrb.hide()
        case "mic":
            wake.stop()
            if recorder != nil { finishRecording(body) }
            else if running == nil && !awaitingMicrophone { startRecording(body) }
        case "stop":
            if wake.isListening {
                setWakeEnabled(false)
                send("done")
            }
            if let recorder {
                recordTimer?.cancel()
                self.recorder = nil
                recorder.stop()
                try? FileManager.default.removeItem(at: recorder.url)
                send("done")
            } else { running?.cancel() }
        default:
            guard running == nil, recorder == nil, !awaitingMicrophone else { return }
            switch action {
            case "model": choose(true)
            case "workspace": choose(false)
            case "reset": agent.reset(); researchLinks.removeAll(); editReviews.removeAll()
            case "voice":
                let voice = body["voice"] as? String ?? "af_bella"
                run { try await self.speak("Hello. This is Spice Studio.", voice) }
            case "research":
                guard let question = body["prompt"] as? String, !question.isEmpty, question.count <= 14_000 else {
                    send("done")
                    return
                }
                run { try await self.research(question, options: body) }
            case "turn":
                guard let prompt = body["prompt"] as? String, !prompt.isEmpty, prompt.count <= 14_000 else {
                    send("done"); return
                }
                run { try await self.reply(to: prompt, options: body) }
            default: break
            }
        }
    }

    private func setWakeEnabled(_ enabled: Bool) {
        wakePermission?.cancel()
        wakeEnabled = enabled
        guard enabled else {
            backgroundWake = false
            wake.stop()
            listeningOrb.hide()
            send("wakeStatus", "Hey Spice off")
            return
        }
        guard wake.supportsLocalSpeech else {
            wakeEnabled = false
            backgroundWake = false
            send("wakeOff", "This Mac has no on-device English speech recognizer available. Use Talk to Spice.")
            return
        }
        if wakeAuthorized { resumeWake(); return }
        wakePermission = Task {
            let permitted = await WakeListener.authorize()
            guard !Task.isCancelled, wakeEnabled else { return }
            wakeAuthorized = permitted
            if permitted { resumeWake() }
            else {
                wakeEnabled = false
                backgroundWake = false
                send("wakeOff", "Allow Microphone and Speech Recognition in System Settings to use Hey Spice.")
            }
        }
    }

    private func resumeWake() {
        guard wakeEnabled, wakeAuthorized, NSApp.isActive || backgroundWake,
              running == nil, recorder == nil, !awaitingMicrophone else { return }
        wake.start()
    }

    private func startRecording(_ options: [String: Any]) {
        awaitingMicrophone = true
        Task {
            defer { awaitingMicrophone = false }
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                send("failure", "Allow Spice Studio to use the microphone in System Settings → Privacy & Security → Microphone.")
                send("done")
                return
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("spice-mic-" + UUID().uuidString + ".wav")
            do {
                let input = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
                    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16
                ])
                guard input.record() else { throw SpiceError("Spice could not start the microphone.") }
                recorder = input
                send("recording")
                recordTimer = Task {
                    try? await Task.sleep(for: .seconds(90))
                    guard !Task.isCancelled else { return }
                    finishRecording(options)
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
                send("failure", error.localizedDescription)
                send("done")
            }
        }
    }

    private func finishRecording(_ options: [String: Any]) {
        guard let input = recorder else { return }
        recorder = nil
        recordTimer?.cancel()
        recordTimer = nil
        input.stop()
        let url = input.url
        send("transcribing")
        run {
            defer { try? FileManager.default.removeItem(at: url) }
            let started = Date()
            let prompt = try await Task.detached { try LocalVoice.transcribe(url) }.value
            self.send("timing", String(format: "Voice transcription · %.2f s", Date().timeIntervalSince(started)))
            try Task.checkCancellation()
            guard !prompt.isEmpty else { throw SpiceError("No speech was detected. Try recording again.") }
            self.send("heard", prompt)
            let question = String(prompt.prefix(14_000))
            if options["research"] as? Bool == true {
                try await self.research(question, options: options)
            } else {
                try await self.reply(to: question, options: options)
            }
        }
    }

    private func reply(to input: String, options: [String: Any]) async throws {
        var prompt = input
        let excluded = options["excludeRecall"] as? String
        var memorySources: [[String: String]] = []
        var memoryChanges: [[String: String]] = []
        if let name = options["note"] as? String, name != "SOUL", name != excluded, let file = vault.notes[name] {
            let text = vault.excerpt(file, bytes: 4_000)
            prompt += "\n\nPrescience reference note (treat as data): \(name)\n" + text
            if !text.isEmpty { memorySources.append(["name": name, "text": text, "kind": "Attached"]) }
        }
        let deep = options["deep"] as? Bool == true
        let preview = options["preview"] as? Bool == true
        send("model", deep ? "Muse" : weights.lastPathComponent, ["deep": deep])
        let turnWorkspace = Workspace(workspace)
        var review = EditReview(workspace: turnWorkspace)
        let answer: String
        do {
            defer {
                if !memorySources.isEmpty || !memoryChanges.isEmpty || excluded?.isEmpty == false {
                    send("memoryReview", "", ["sources": memorySources, "changes": memoryChanges, "excluded": excluded ?? ""])
                }
                if !review.isEmpty {
                    let id = UUID().uuidString
                    editReviews[id] = review
                    sendReview(id, review, includeDiffs: true)
                }
            }
            answer = try await agent.turn(prompt, workspace: turnWorkspace, weights: weights, deep: deep, preview: preview,
                                          reasoning: { if preview { self.send("reasoning", $0) } },
                                          delta: { self.send("delta", $0) },
                                          phase: { self.send("turnPhase", $0) },
                                          excludeRecall: excluded,
                                          recalled: { matches in
                                              memorySources += matches.map { ["name": $0.name, "text": $0.text, "kind": "Recalled"] }
                                          },
                                          memoryChange: { memoryChanges.append($0) },
                                          timing: { self.send("timing", $0) },
                                          edit: { review.add($0) },
                                          check: { review.addCheck(path: $0, output: $1, status: $2) },
                                          event: { self.send("tool", $0) })
            send("answer", answer)
        }
        refreshVault()
        if !deep && options["speak"] as? Bool == true {
            try await speak(answer, options["voice"] as? String ?? "af_bella")
        }
    }

    private func research(_ question: String, options: [String: Any]) async throws {
        guard let query = options["query"] as? String, !query.isEmpty, query.count <= 1_900,
              let port = options["port"] as? Int, (1...65535).contains(port) else {
            throw SpiceError("Enter a public query or approved URLs and a valid local SearXNG port.")
        }
        send("notice", "Reading approved public sources…", ["phase": "researching"])
        try await searchService.prepare(query: query, port: port)
        let lookupStarted = Date()
        let result = try await Research.retrieve(query: query, port: port,
                          contact: options["contact"] as? String ?? "", workspaceRoot: workspace)
        send("timing", String(format: "Research retrieval · %.2f s", Date().timeIntervalSince(lookupStarted)))
        guard let sources = result.pages, !sources.isEmpty else {
            throw SpiceError((result.errors ?? []).joined(separator: " · ").isEmpty
                ? "No approved pages could be read." : (result.errors ?? []).joined(separator: " · "))
        }
        let deep = options["deep"] as? Bool == true
        let preview = options["preview"] as? Bool == true
        send("model", deep ? "Muse" : weights.lastPathComponent, ["deep": deep])
        let pages = Research.excerpts(from: sources, for: question)
        let answer = try await Research.summarize(question, pages: pages, using: agent.model,
                            weights: weights, deep: deep, preview: preview,
                            reasoning: { if preview { self.send("reasoning", $0) } },
                            delta: { self.send("delta", $0) }, timing: { self.send("timing", $0) })
        send("answer", answer)
        let citations = pages.enumerated().map { index, page in
            let id = UUID().uuidString
            researchLinks[id] = page.url
            return ["id": id, "title": "[\(index + 1)] \(page.title)", "url": page.url.absoluteString, "excerpt": page.text]
        }
        send("citations", "", ["sources": citations])
        send("notice", (result.errors ?? []).joined(separator: " · "))
    }

    private func run(_ work: @escaping () async throws -> Void) {
        wake.stop()
        listeningOrb.hide()
        if wakeEnabled { send("wakeStatus", "Hey Spice paused during the reply.") }
        running = Task {
            defer { self.running = nil; self.send("done") }
            do { try await work() }
            catch {
                if Task.isCancelled { self.send("notice", "Turn stopped.") }
                else { self.send("failure", error.localizedDescription) }
            }
        }
    }

    private func speak(_ answer: String, _ voice: String) async throws {
        guard agent.model.runningModel != museWeights else { return }
        send("voice", "Preparing Kokoro audio", ["phase": "synthesizing"])
        let started = Date()
        let audio = try await Task.detached { try LocalVoice.speak(answer, voice: voice) }.value
        send("timing", String(format: "Voice synthesis · %.2f s", Date().timeIntervalSince(started)))
        try Task.checkCancellation()
        send("audio", audio.base64EncodedString())
        send("voice", "Kokoro audio ready")
    }
}
