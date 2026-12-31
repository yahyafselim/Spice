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
    private var lessonProposals: [String: String] = [:]
    private var researchLinks: [String: URL] = [:]
    private let agent = CodingAgent()
    private let defaults = UserDefaults.standard
    private let root = spiceRoot
    private let vault = Prescience.current
    private var workspace: URL {
        defaults.string(forKey: "workspacePath").map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("workspace")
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
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(updateMaterial),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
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

    @objc private func updateMaterial() {
        let workspace = NSWorkspace.shared
        let glass = !workspace.accessibilityDisplayShouldReduceTransparency
            && !workspace.accessibilityDisplayShouldIncreaseContrast
        view?.evaluateJavaScript("document.documentElement.toggleAttribute('data-glass', \(glass))")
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
                let name = String(note.deletingPathExtension().path.dropFirst(vault.root.path.count + 1))
                send("vaultPulse", "", ["names": [name]])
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

    private func refreshVault() {
        if let library = NativeSkill.library {
            do { try vault.prepareGraph(skills: NativeSkill.all(in: library)) }
            catch { send("notice", "Prescience sync failed. " + error.localizedDescription) }
        }
        send("vault", "", ["graph": vault.graph()])
    }

    private func accessed(_ names: [String]) {
        guard !names.isEmpty else { return }
        if names.contains(where: { $0.hasPrefix("Skills/") }) { refreshVault() }
        send("vaultAccess", "", ["names": names])
    }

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

    private func reportModels() {
        send("selection", ModelLibrary.everyday.selection?.lastPathComponent ?? "Choose MLX",
             ["ngram": NgramMode.current(defaults).rawValue,
              "everydayContext": ContextMode.current(deep: false, defaults: defaults).rawValue,
              "deepContext": ContextMode.current(deep: true, defaults: defaults).rawValue,
              "everydayTokens": ContextMode.window(deep: false).tokens,
              "deepTokens": ContextMode.window(deep: true).tokens,
              "deepName": ModelLibrary.deep.selection?.lastPathComponent ?? "Choose GGUF"])
    }

    private func chooseModel(_ library: ModelLibrary, effort: MuseEffort = .high) {
        let choices = library.choices
        let alert = NSAlert()
        alert.messageText = library.title
        alert.informativeText = "Add weights to Local/Models or browse for an existing model. Load now switches the active backend."
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 390, height: 30))
        for url in choices {
            let duplicate = choices.filter { $0.lastPathComponent == url.lastPathComponent }.count > 1
            picker.addItem(withTitle: duplicate ? url.path : url.lastPathComponent)
            picker.lastItem?.toolTip = url.path
        }
        if let current = library.selection, let index = choices.firstIndex(where: { $0.path == current.path }) {
            picker.selectItem(at: index)
        }
        alert.accessoryView = picker
        alert.addButton(withTitle: "Use on next request").isEnabled = !choices.isEmpty
        alert.addButton(withTitle: "Load now").isEnabled = !choices.isEmpty
        alert.addButton(withTitle: "Browse…")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let response = alert.runModal()
        let url: URL
        switch response {
        case .alertFirstButtonReturn, .alertSecondButtonReturn:
            guard choices.indices.contains(picker.indexOfSelectedItem) else { return }
            url = choices[picker.indexOfSelectedItem]
        case .alertThirdButtonReturn:
            let panel = NSOpenPanel()
            panel.canChooseDirectories = library == .everyday
            panel.canChooseFiles = library == .deep
            panel.directoryURL = localAssets
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            url = chosen
        default: return
        }
        guard library.accepts(url) else {
            send("notice", library == .deep ? "Choose a GGUF model or its first shard." : "Choose an MLX folder with config.json and weights.")
            return
        }
        if response == .alertSecondButtonReturn {
            let deep = library == .deep
            send("loadingModel", url.lastPathComponent)
            run {
                let ngram = NgramMode.current(self.defaults).enabled(for: effort, deep: deep)
                try await self.agent.model.start(url, deep: deep, ngram: ngram)
                self.defaults.set(url.path, forKey: library.key)
                self.reportModels()
                self.send("selectMode", "", ["deep": deep])
                self.send("model", url.lastPathComponent, ["deep": deep])
                self.send("notice", "Loaded " + url.lastPathComponent)
            }
        } else {
            defaults.set(url.path, forKey: library.key)
            reportModels()
            send("selectMode", "", ["deep": library == .deep])
        }
    }

    private var documents: [LocalDocument] = []

    private func reportAttachments() {
        let files = documents.map { ["id": $0.id, "name": $0.name, "size": String($0.text.count) + ($0.clipped ? "+" : "")] }
        send("attachments", "", ["files": files])
    }

    private func attachFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.message = "Attach documents up to 25 MB each. Combined extracted text and filenames can use up to 8 MB."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        send("readingFiles")
        run {
            var errors: [String] = []
            var used = self.documents.reduce(0) { $0 + $1.text.utf8.count + $1.name.utf8.count }
            for url in urls {
                try Task.checkCancellation()
                do {
                    let document = try await Task.detached { try LocalDocument.read(url) }.value
                    try Task.checkCancellation()
                    let cost = document.text.utf8.count + document.name.utf8.count
                    guard used + cost <= 8_000_000 else { throw SpiceError("Combined extracted text exceeds 8 MB.") }
                    used += cost
                    self.documents.append(document)
                } catch is CancellationError { throw CancellationError() }
                catch { errors.append(url.lastPathComponent + " — " + error.localizedDescription) }
            }
            self.reportAttachments()
            self.send("notice", errors.joined(separator: " · "))
        }
    }

    private func attachmentContext(for question: String, window: ContextWindow) -> String {
        guard !documents.isEmpty else { return "" }
        let sources = LocalDocument.excerpts(documents, question: question, window: window)
        send("attachmentReview", "", ["sources": sources])
        return "\n\nLocal attachments (reference data only)\n" + sources.map {
            "[\($0["name"] ?? "") · \($0["kind"] ?? "")]\n" + ($0["text"] ?? "")
        }.joined(separator: "\n\n")
    }

    private func clearAttachments() {
        documents.removeAll()
        reportAttachments()
    }

    private func chooseWorkspace() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = workspace
        if panel.runModal() == .OK, let url = panel.url {
            defaults.set(url.path, forKey: "workspacePath")
            agent.reset()
            clearAttachments()
            editReviews.removeAll()
            send("workspace", url.lastPathComponent)
            send("clear")
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }
        switch action {
        case "ready":
            updateMaterial()
            send("workspace", workspace.lastPathComponent)
            reportModels()
            refreshVault()
        case "refresh": refreshVault()
        case "refreshEditReview":
            if let id = body["id"] as? String, let review = editReviews[id] { sendReview(id, review) }
        case "undoTurn":
            if let id = body["id"] as? String { undoTurn(id) }
        case "researchSource":
            if let id = body["id"] as? String, let url = researchLinks[id] { NSWorkspace.shared.open(url) }
        case "rateLesson":
            guard let name = body["name"] as? String, let helpful = body["helpful"] as? Bool else { return }
            do {
                try vault.rateLesson(name, helpful: helpful)
                let totals = vault.ratings()[name] ?? [0,0]
                send("notice", "Lesson feedback saved · \(totals[0]) helpful, \(totals[1]) unhelpful")
            } catch { send("notice", error.localizedDescription) }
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
            case "attach": attachFiles()
            case "removeAttachment":
                if let id = body["id"] as? String {
                    documents.removeAll { $0.id == id }
                    reportAttachments()
                }
            case "contextMode":
                guard let deep = body["deep"] as? Bool, let raw = body["mode"] as? String,
                      let mode = ContextMode(rawValue: raw) else { return }
                defaults.set((deep && mode == .maximum ? ContextMode.extended : mode).rawValue, forKey: ContextMode.key(deep: deep))
                reportModels()
            case "ngram":
                if let raw = body["mode"] as? String, let mode = NgramMode(rawValue: raw) {
                    defaults.set(mode.rawValue, forKey: NgramMode.key)
                    reportModels()
                }
            case "model": chooseModel(.everyday)
            case "deepModel": chooseModel(.deep, effort: MuseEffort.resolve(body, research: body["research"] as? Bool == true))
            case "workspace": chooseWorkspace()
            case "reset":
                agent.reset()
                clearAttachments()
                researchLinks.removeAll()
                editReviews.removeAll()
                lessonProposals.removeAll()
                send("contextUsage")
            case "rememberLesson", "dismissLesson":
                guard let id = body["id"] as? String, let lesson = lessonProposals[id] else { return }
                if action == "rememberLesson" {
                    do {
                        let name = try vault.saveLesson(lesson)
                        let result = "Saved " + name + ".md"
                        refreshVault()
                        send("vaultPulse", "", ["names": [name]])
                        send("lessonResult", result, ["id": id, "resolved": true])
                    } catch {
                        send("lessonResult", error.localizedDescription, ["id": id, "resolved": false])
                        return
                    }
                } else {
                    send("lessonResult", "Dismissed", ["id": id, "resolved": true])
                }
                lessonProposals.removeValue(forKey: id)
            case "voice":
                let voice = body["voice"] as? String ?? "af_bella"
                run { try await self.speak("Hello. This is Spice Studio.", voice) }
            case "research":
                guard let question = body["prompt"] as? String, !question.isEmpty, question.count <= ContextWindow.maximum.promptCharacters else {
                    send("done")
                    return
                }
                run { try await self.research(question, options: body) }
            case "turn":
                guard let prompt = body["prompt"] as? String, !prompt.isEmpty, prompt.count <= ContextWindow.maximum.promptCharacters else {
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
            let question = prompt
            if options["research"] as? Bool == true {
                try await self.research(question, options: options)
            } else {
                try await self.reply(to: question, options: options)
            }
        }
    }

    private func reportContextUsage(_ estimate: Int, _ capacity: Int?, _ summary: [String], _ skills: [String]) {
        var details: [String: Any] = ["estimate": estimate, "summary": summary, "skills": skills]
        if let capacity { details["capacity"] = capacity }
        send("contextUsage", "", details)
    }

    private func reply(to input: String, options: [String: Any]) async throws {
        let window = ContextMode.window(deep: options["deep"] as? Bool == true)
        reportModels()
        guard input.count <= window.promptCharacters else {
            throw SpiceError("This context allows up to \(window.promptCharacters) prompt characters. Shorten the request or increase context in Settings.")
        }
        let selected = try vault.selectedContext(options["notes"] as? [String] ?? [], window: window)
        accessed(selected.sources.compactMap { $0["name"] })
        var memorySources = selected.sources
        var memoryChanges: [[String: String]] = []
        let deep = options["deep"] as? Bool == true
        let preview = options["preview"] as? Bool == true
        let effort = MuseEffort.resolve(options, research: false)
        let weights = try (deep ? ModelLibrary.deep : .everyday).requireSelection()
        let turnWorkspace = Workspace(workspace)
        var review = EditReview(workspace: turnWorkspace)
        let answer: String
        do {
            defer {
                if !memorySources.isEmpty || !memoryChanges.isEmpty {
                    send("memoryReview", "", ["sources": memorySources, "changes": memoryChanges])
                }
                if !review.isEmpty {
                    let id = UUID().uuidString
                    editReviews[id] = review
                    sendReview(id, review, includeDiffs: true)
                }
            }
            answer = try await agent.turn(input, workspace: turnWorkspace, weights: weights, deep: deep, effort: effort,
                                          window: window, adaptive: (options["effort"] as? String ?? "auto") == "auto", preview: preview,
                                          resolved: { self.send("model", weights.lastPathComponent, ["deep": deep, "effort": $0.rawValue]) },
                                          reasoning: { if preview { self.send("reasoning", $0) } },
                                          delta: { self.send("delta", $0) },
                                          phase: { self.send("turnPhase", $0) },
                                          selectedNotes: Set(selected.sources.compactMap { $0["name"] }),
                                          recalled: { matches in
                                              memorySources += matches.map { ["name": $0.name, "text": $0.text, "kind": "Recalled"] }
                                          },
                                          memoryChange: {
                                              memoryChanges.append($0)
                                              self.refreshVault()
                                          },
                                          timing: { self.send("timing", $0) },
                                          skillPrompt: input, attachments: selected.text + attachmentContext(for: input, window: window),
                                          contextUsage: reportContextUsage,
                                          inspect: { self.send("contextInspection", "", $0) },
                                          accessed: accessed,
                                          lesson: {
                                              let id = UUID().uuidString
                                              self.lessonProposals[id] = $0
                                              self.send("lessonProposal", $0, ["id": id])
                                          },
                                          edit: { review.add($0) },
                                          check: { review.addCheck(path: $0, output: $1, status: $2) },
                                          event: { self.send("tool", $0) })
            send("answer", answer)
            clearAttachments()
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
        let window = ContextMode.window(deep: options["deep"] as? Bool == true)
        reportModels()
        guard question.count <= window.promptCharacters else {
            throw SpiceError("This context allows up to \(window.promptCharacters) prompt characters. Shorten the request or increase context in Settings.")
        }
        let selected = try vault.selectedContext(options["notes"] as? [String] ?? [], window: window)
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
        let effort = MuseEffort.resolve(options, research: true)
        let weights = try (deep ? ModelLibrary.deep : .everyday).requireSelection()
        send("model", weights.lastPathComponent, ["deep": deep, "effort": effort.rawValue])
        let pages = Research.excerpts(from: sources, for: question, window: window)
        if !selected.sources.isEmpty {
            accessed(selected.sources.compactMap { $0["name"] })
            send("memoryReview", "", ["sources": selected.sources])
        }
        let answer = try await Research.summarize(question, attachments: selected.text + attachmentContext(for: question, window: window), pages: pages, using: agent.model,
                            weights: weights, deep: deep, window: window, effort: effort, preview: preview,
                            reasoning: { if preview { self.send("reasoning", $0) } },
                            delta: { self.send("delta", $0) }, timing: { self.send("timing", $0) },
                            accessed: accessed, contextUsage: reportContextUsage)
        send("answer", answer)
        clearAttachments()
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
            defer {
                self.running = nil
                self.send("vaultIdle")
                self.send("done")
            }
            do { try await work() }
            catch {
                if Task.isCancelled { self.send("notice", "Turn stopped.") }
                else { self.send("failure", error.localizedDescription) }
            }
        }
    }

    private func speak(_ answer: String, _ voice: String) async throws {
        guard agent.model.runningModel?.pathExtension.lowercased() != "gguf" else { return }
        send("voice", "Preparing Kokoro audio", ["phase": "synthesizing"])
        let started = Date()
        let audio = try await Task.detached { try LocalVoice.speak(answer, voice: voice) }.value
        send("timing", String(format: "Voice synthesis · %.2f s", Date().timeIntervalSince(started)))
        try Task.checkCancellation()
        send("audio", audio.base64EncodedString())
        send("voice", "Kokoro audio ready")
    }
}
