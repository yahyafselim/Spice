import AppKit

@main
enum Entry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count >= 2 && args[1] == "--tune-everyday" {
            Task { @MainActor in
                do {
                    guard args.count <= 3 else { throw SpiceError("Usage: Spice --tune-everyday [MLX-folder]") }
                    let weights = try args.count == 3 ? URL(fileURLWithPath: args[2], isDirectory: true) : ModelLibrary.everyday.requireSelection()
                    try await EverydayInference.calibrate(weights)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }
            }
            RunLoop.main.run()
            return
        }
        if args.count >= 2 && args[1] == "--tune-metal" {
            do {
                guard args.count <= 3 else { throw SpiceError("Usage: Spice --tune-metal [model.gguf]") }
                let weights = try args.count == 3 ? URL(fileURLWithPath: args[2]) : ModelLibrary.deep.requireSelection()
                try MetalTuning.tune(weights)
                return
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
        }
        if args.count == 3 && args[1] == "--check-tools" {
            do {
                let workspace = Workspace(URL(fileURLWithPath: args[2]))
                let name = "hello.py"
                _ = try workspace.call("write_file", ["path": name, "contents": "print('Hello, world!')\n"])
                let match = try workspace.call("search_workspace", ["query": "Hello, world!"])
                guard match.output.contains("hello.py:1:") else { throw SpiceError("Workspace search missed hello.py.") }
                let first = try workspace.call("run_python", ["path": name])
                guard first.ok && first.output == "Exit 0\nHello, world!\n" else { throw SpiceError(first.output) }
                var context = RequestContext()
                let file = ["path": name]
                let snapshot = try workspace.call("read_file", file).output
                let messages: [RequestContext.Message] = [
                    ["role": "assistant", "tool_calls": [["id": "read"], ["id": "check"]]],
                    ["role": "tool", "tool_call_id": "read", "content": snapshot],
                    ["role": "tool", "tool_call_id": "check", "content": first.output]
                ]
                context.record(index: 1, name: "read_file", arguments: file, succeeded: true, edited: false)
                context.record(index: 2, name: "run_python", arguments: file, succeeded: true, edited: false)
                _ = try workspace.call("edit_file", ["path": name, "old": "Hello, world!", "new": "Hello, Spice!"])
                let stale = context.plan(history: messages, workspace: workspace, exact: false)
                let kept = context.compact(messages, dropping: Set(stale.removed.keys))
                guard stale.immediate == [1], kept.count == 2, (kept.first?["tool_calls"] as? [[String: String]]) == [["id": "check"]] else {
                    throw SpiceError("Stale read removal broke a parallel tool call.")
                }
                context.record(index: 3, name: "edit_file", arguments: file, succeeded: true, edited: true)
                let updated = messages + [["role": "tool", "content": "Edited"]]
                let edited = context.plan(history: updated, workspace: workspace, exact: false)
                guard edited.removed.count == 2, edited.immediate.isEmpty,
                      context.plan(history: updated, workspace: workspace, exact: true).removed[2] == nil else {
                    throw SpiceError("Check expiry did not respect exact output requests.")
                }
                let second = try workspace.call("run_python", ["path": name])
                guard second.ok && second.output == "Exit 0\nHello, Spice!\n" else { throw SpiceError(second.output) }
                let original = try Data(contentsOf: workspace.root.appendingPathComponent(name))
                var review = EditReview(workspace: workspace)
                let created = "review/new.txt"
                let changed = "review/changed.txt"
                for (path, text) in [(name, "print('First edit')\n"), (name, "print('Second edit')\n"),
                                     (created, "Created\n"), (changed, "Spice version\n")] {
                    guard let edit = try workspace.trackedCall("write_file", ["path": path, "contents": text]).edit else {
                        throw SpiceError("Workspace changes were not captured.")
                    }
                    review.add(edit)
                }
                try "External version\n".write(to: workspace.root.appendingPathComponent(changed),
                                                 atomically: true, encoding: .utf8)
                guard review.differences(name).contains("+ print('Second edit')"),
                      review.differences(name).contains("- print('Hello, Spice!')"),
                      review.status(changed) == "Changed outside this turn" else {
                    throw SpiceError("The review missed the combined diff or a conflict.")
                }
                let restored = review.undo()
                guard Set(restored) == [name, created], review.undo().isEmpty,
                      try Data(contentsOf: workspace.root.appendingPathComponent(name)) == original,
                      !FileManager.default.fileExists(atPath: workspace.root.appendingPathComponent(created).path),
                      try String(contentsOf: workspace.root.appendingPathComponent(changed), encoding: .utf8) == "External version\n" else {
                    throw SpiceError("Undo failed to restore safe changes and preserve the external edit.")
                }
                print("Workspace review captured combined diffs and undo preserved the external edit.")
                print(first.output + second.output)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
        } else if args.count == 3 && args[1] == "--check-research" {
            Task { @MainActor in
                let model = LocalModel()
                let searchService = SearchService()
                var status: Int32 = 0
                do {
                    try await searchService.prepare(query: args[2], port: SearchService.port)
                    let result = try await Research.retrieve(query: args[2], port: SearchService.port, contact: "",
                                                              workspaceRoot: spiceRoot.appendingPathComponent("workspace"))
                    guard let pages = result.pages, !pages.isEmpty else { throw SpiceError("No sources were read.") }
                    let question = "What is this documentation page about? Cite it with [1]."
                    let answer = try await Research.summarize(question,
                                              pages: Research.excerpts(from: pages, for: question), using: model, weights: defaultWeights, deep: false,
                                              preview: false, reasoning: { _ in })
                    guard answer.contains("[1]") else { throw SpiceError("The local answer did not cite the page.") }
                    print("Research read and cited \(pages[0].url.absoluteString)")
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    status = 1
                }
                model.stop()
                searchService.stop()
                exit(status)
            }
            RunLoop.main.run()
        } else if args.count == 3 && args[1] == "--check-memory" {
            Task { @MainActor in
                let folder = URL(fileURLWithPath: args[2])
                let brain = Prescience(root: folder)
                let agent = CodingAgent(brain: brain)
                var status: Int32 = 0
                do {
                    for name in ["SOUL", "Safeguards", "Preferences", "Memories", "Knowledge"] {
                        let url = folder.appendingPathComponent(name + ".md")
                        guard !FileManager.default.fileExists(atPath: url.path) else {
                            throw SpiceError("Use a new empty directory for the memory test.")
                        }
                        let text = name == "SOUL" ? "# SOUL\n[[Preferences]] [[Safeguards]] [[Memories]]" : "# \(name)\n"
                        try text.write(to: url, atomically: true, encoding: .utf8)
                    }
                    _ = try brain.memory(["action": "append", "path": "Trial Topic", "text": "Initial isolated topic entry."])
                    _ = try brain.memory(["action": "replace", "path": "Trial Topic", "old": "Initial isolated topic entry.", "text": "Updated isolated topic entry."])
                    guard brain.directive("Knowledge").contains("[[Trial Topic]]"),
                          brain.recall("updated isolated").contains("Updated isolated topic entry."),
                          brain.recalledNotes("updated isolated", excluding: "Trial Topic").isEmpty else {
                        throw SpiceError("Topic creation, indexing or correction failed.")
                    }
                    for protected in ["SOUL", "Safeguards", "../outside"] {
                        guard (try? brain.memory(["action": "append", "path": protected, "text": "Blocked test entry."])) == nil else {
                            throw SpiceError("Memory accepted an unsafe write.")
                        }
                    }
                    let workspace = Workspace(folder)
                    let marker = "saffron-otter"
                    _ = try await agent.turn(
                        "Remember this confirmed durable preference in Prescience Preferences: My build-log label is saffron-otter. Use the memory tool to save it now.",
                        workspace: workspace, weights: defaultWeights, event: { _ in })
                    guard brain.directive("Preferences").contains(marker) else {
                        throw SpiceError("The model did not save the preference to Markdown.")
                    }
                    agent.reset()
                    let recalled = try await agent.turn("What is my build-log label? Answer with the label from Prescience.",
                                                       workspace: workspace, weights: defaultWeights, event: { _ in })
                    guard recalled.lowercased().contains(marker) else {
                        throw SpiceError("The fresh chat did not recall the saved preference.")
                    }
                    print("Topic creation, correction, indexing, protected writes, and fresh-chat recall passed.")
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    status = 1
                }
                agent.model.stop()
                exit(status)
            }
            RunLoop.main.run()
        } else if args.count == 3 && args[1] == "--check-site" {
            Task { @MainActor in
                let workspace = Workspace(URL(fileURLWithPath: args[2]))
                let agent = CodingAgent()
                var status: Int32 = 0
                do {
                    _ = try await agent.turn("Design a compact personal portfolio website for fictional designer Alex Sample. Save portfolio/index.html and portfolio/styles.css. Include a short About section and one sample project. Reference the local CSS file. Check the files before you finish.",
                                             workspace: workspace, weights: defaultWeights, event: { if !$0.contains("\n") { print($0); fflush(stdout) } })
                    let html = try workspace.call("read_file", ["path": "portfolio/index.html"]).output
                    let css = try workspace.call("read_file", ["path": "portfolio/styles.css"]).output
                    guard html.lowercased().contains("<!doctype html"), html.contains("Alex Sample"),
                          html.contains("styles.css"), css.contains("{") else {
                        throw SpiceError("The portfolio did not pass its file and stylesheet checks.")
                    }
                    print("Portfolio HTML and its referenced local stylesheet passed.")
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    status = 1
                }
                agent.model.stop()
                exit(status)
            }
            RunLoop.main.run()
        } else if args.count == 3 && args[1] == "--check-qwen-preview" {
            Task { @MainActor in
                let workspace = Workspace(URL(fileURLWithPath: args[2]))
                let agent = CodingAgent()
                var status: Int32 = 0
                do {
                    var chunks = 0
                    _ = try await agent.turn("Create preview-check/hello.py that prints exactly Hello, Spice! Run it and report the output.",
                                             workspace: workspace, weights: defaultWeights, preview: true,
                                             reasoning: { if !$0.isEmpty { chunks += 1 } }, event: { _ in })
                    let result = try workspace.call("run_python", ["path": "preview-check/hello.py"])
                    guard chunks > 0, result.ok, result.output == "Exit 0\nHello, Spice!\n" else {
                        throw SpiceError("Everyday model reasoning or workspace validation failed.")
                    }
                    print("Everyday model streamed \(chunks) reasoning chunks and its Python file passed.")
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    status = 1
                }
                agent.model.stop()
                exit(status)
            }
            RunLoop.main.run()
        } else if args.count == 2 && args[1] == "--check-voice" {
            do {
                let wav = FileManager.default.temporaryDirectory.appendingPathComponent("spice-check-" + UUID().uuidString + ".wav")
                defer { try? FileManager.default.removeItem(at: wav) }
                let audio = try LocalVoice.speak("Hello Spice. The audio test passed.", voice: "af_bella")
                try audio.write(to: wav)
                guard audio.starts(with: Data("RIFF".utf8)), audio.count > 44,
                      try LocalVoice.transcribe(wav).lowercased().contains("audio test passed") else {
                    throw SpiceError("The local voice round-trip failed.")
                }
                guard CodingAgent.systemText(deep: false).contains("<spice_soul>"),
                      CodingAgent.systemText(deep: true).contains("<spice_soul>") else {
                    throw SpiceError("SOUL.md was not loaded for both modes.")
                }
                print("Kokoro → Whisper passed. Both modes loaded SOUL.md.")
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
        } else if args.count == 3 && args[1] == "--check-switch" {
            Task { @MainActor in
                let agent = CodingAgent()
                let workspace = Workspace(URL(fileURLWithPath: args[2]))
                defer { agent.model.stop() }
                var status: Int32 = 0
                do {
                    let first = try await agent.turn("What is 2 plus 3? Answer with the digit.", workspace: workspace,
                                                     weights: defaultWeights, event: { _ in })
                    guard first.contains("5"), agent.model.runningModel == defaultWeights else {
                        throw SpiceError("Default Everyday did not pass.")
                    }
                    print("Everyday answered correctly."); fflush(stdout)
                    var chunks = 0
                    let deep = try await agent.turn("What is 6 times 7? Answer with the number and one short sentence.",
                                                    workspace: workspace, weights: try ModelLibrary.deep.requireSelection(), deep: true,
                                                    reasoning: { _ in chunks += 1 }, event: { _ in })
                    guard deep.contains("42"), agent.model.runningModel == ModelLibrary.deep.selection, chunks > 0 else {
                        throw SpiceError("Deep model did not pass its answer or reasoning stream check.")
                    }
                    print("Deep model answered correctly and streamed reasoning."); fflush(stdout)
                    let last = try await agent.turn("What is 8 times 7? Answer with the number.", workspace: workspace,
                                                    weights: defaultWeights, event: { _ in })
                    guard last.contains("56"), agent.model.runningModel == defaultWeights else {
                        throw SpiceError("Switching back to Everyday failed.")
                    }
                    print("Everyday reloaded and answered correctly.")
                    let audio = try await Task.detached { try LocalVoice.speak("Hello from Spice Studio.", voice: "af_bella") }.value
                    guard audio.starts(with: Data("RIFF".utf8)), audio.count > 44 else { throw SpiceError("Invalid WAV.") }
                    print("Kokoro rendered \(audio.count) WAV bytes with Everyday selected.")
                    let path = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                        .appendingPathComponent("Prescience")
                    let vault = Prescience(root: path)
                    guard vault.notes["SOUL"] != nil, vault.notes["Goals"] != nil else { throw SpiceError("Prescience notes unavailable.") }
                    print("Prescience listed \(vault.notes.count) notes.")
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    status = 1
                }
                agent.model.stop()
                exit(status)
            }
            RunLoop.main.run()
        } else if args.count == 4 && args[1] == "--check-agent" {
            Task { @MainActor in
                let agent = CodingAgent()
                let weights = URL(fileURLWithPath: args[2])
                let workspace = Workspace(URL(fileURLWithPath: args[3]))
                var status: Int32 = 0
                do {
                    let turns = [
                        ("Create hello.py with Python code that prints exactly Hello, world! Run it with run_python and report its output.", "Hello, world!"),
                        ("Edit hello.py to print exactly Hello, Spice! Then run it with run_python and report its output.", "Hello, Spice!"),
                        ("Rerun hello.py using run_python and report the exact output. Keep the file unchanged.", "Hello, Spice!")
                    ]
                    for (prompt, expected) in turns {
                        var activity: [String] = []
                        let answer = try await agent.turn(prompt, workspace: workspace, weights: weights) {
                            activity.append($0)
                            print($0)
                        }
                        let evidence = "Exit 0\n" + expected + "\n"
                        guard activity.contains(evidence), answer.contains(expected) else {
                            throw SpiceError("Missing model-triggered validation for " + expected)
                        }
                        let result = try workspace.call("run_python", ["path": "hello.py"])
                        guard result.ok, result.output == evidence else { throw SpiceError(result.output) }
                        print(answer)
                    }
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    status = 1
                }
                agent.model.stop()
                exit(status)
            }
            RunLoop.main.run()
        } else {
            let app = NSApplication.shared
            let studio = Studio()
            app.setActivationPolicy(.regular)
            app.delegate = studio
            withExtendedLifetime(studio) { app.run() }
        }
    }
}
