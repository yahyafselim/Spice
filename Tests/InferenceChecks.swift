import Foundation

@main enum InferenceChecks {
    @MainActor static func main() throws {
        let routes: [(String, MuseEffort)] = [
            ("Fix a typo", .low), ("Implement a parser", .medium),
            ("Debug a race condition", .high), ("Redesign the architecture", .xhigh)
        ]
        for (prompt, expected) in routes {
            let policy = InferencePolicy(prompt, skills: ["coding"], requested: .high, adaptive: true)
            precondition(policy.effort == expected)
        }
        for (effort, expected) in [(MuseEffort.low, 0), (.medium, 256), (.high, 512), (.xhigh, 1024)] {
            precondition(EverydayInference.budget("Task", preview: true, effort: effort) == expected)
            precondition(EverydayInference.budget("Task", preview: false, effort: effort) == 0)
        }
        precondition(EverydayInference.budget("Hello!", preview: true, effort: .high) == 0)
        let smallest = try EverydayInference.choose([256: 10.4, 512: 10.0, 1024: 11.2])
        let fastest = try EverydayInference.choose([256: 13, 512: 12, 1024: 10])
        precondition(smallest == 256 && fastest == 1024)
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        try Data(#"{"model_type":"qwen3_5","text_config":{"mtp_num_hidden_layers":1}}"#.utf8)
            .write(to: fixture.appendingPathComponent("config.json"))
        for tensor in ["model.layers.0.weight", "language_model.mtp.layers.0.weight"] {
            let header = try JSONSerialization.data(withJSONObject: [tensor: ["dtype": "F16"]])
            var size = UInt64(header.count).littleEndian
            let blob = withUnsafeBytes(of: &size) { Data($0) } + header
            try blob.write(to: fixture.appendingPathComponent("model.safetensors"))
            precondition(EverydayInference.hasDraft(fixture) == tensor.contains(".mtp."))
        }
        let suite = "SpiceInferenceTests-" + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        precondition(NgramMode.current(prefs) == .auto)
        for mode in [NgramMode.auto, .on, .off] {
            prefs.set(mode.rawValue, forKey: NgramMode.key)
            precondition(NgramMode.current(prefs) == mode)
            for effort in [MuseEffort.direct, .low, .medium, .high, .xhigh] {
                let explicit = InferencePolicy("Debug this", skills: ["debugging"], requested: effort, adaptive: false)
                precondition(explicit.effort == effort)
                let enabled = mode == .on || (mode == .auto && [.high, .xhigh].contains(effort))
                precondition(mode.enabled(for: explicit.effort, deep: true) == enabled)
                precondition(!mode.enabled(for: explicit.effort, deep: false))
            }
        }
        precondition(MuseEffort.resolve(["effort": "auto"], research: true) == .medium)
        let manual = InferencePolicy("Remember my preferences", skills: [], requested: .medium, adaptive: false)
        precondition(manual.scope == .memory && manual.effort == .medium)
        for scope in [InferencePolicy.Scope.workspace, .memory, .text, .all] {
            let schemas = CodingAgent.schemas(scope)
            let names = schemas.compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
            precondition(names.contains("expand_tools") == (scope != .all))
            precondition(names.contains("memory") == (scope == .all || scope == .memory))
            precondition(names.contains("read_file") == (scope == .all || scope == .workspace))
        }
        let old = (1...60).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "value20 = 20", with: "value20 = 42")
        func version(_ text: String) -> FileVersion {
            FileVersion(bytes: Data(text.utf8), identity: 1, device: 1, modified: Date(), permissions: 384)
        }
        let rows = [["content": old], ["content": new]]
        var reads = FileReads()
        reads.read(path: "a", output: old, index: 0, history: [], full: false)
        reads.edited(WorkspaceEdit(path: "a", before: version(old), after: version(new)))
        reads.read(path: "a", output: new, index: 1, history: rows, full: false)
        let patch = reads.render(rows, dropping: [])[1]["content"] as! String
        precondition(patch.contains("20 | let value20 = 42") && patch.count < new.count)
        precondition(reads.render(rows, dropping: [0])[1]["content"] as? String == new)
        for full in [true, false] {
            var other = reads
            let text = full ? new : new + " external"
            other.read(path: "a", output: text, index: 2, history: rows, full: full)
            precondition(other.render(rows + [["content":text]], dropping: [])[2]["content"] as? String == text)
        }
        let sample = Data(#"[{"n_prompt":512,"avg_ts":64},{"n_gen":128,"avg_ts":8}]"#.utf8)
        precondition(MetalTuning.score(sample) == 24 && MetalTuning.score(Data()) == nil)
        precondition(MetalTuning.candidates.allSatisfy { $0.micro <= $0.batch })
        print("Inference policy checks passed without loading a model.")
    }
}
