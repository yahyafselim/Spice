import Foundation
import CryptoKit

enum EverydayInference {
    static func budget(_ prompt: String, preview: Bool, effort: MuseEffort, research: Bool = false) -> Int {
        guard preview else { return 0 }
        if research { return 512 }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.range(of: #"(?i)^(hi|hey|hello|thanks|thank you|good morning)[.! ]*$"#, options: .regularExpression) != nil {
            return 0
        }
        switch effort {
        case .direct, .low: return 0
        case .medium: return 256
        case .high: return 512
        case .xhigh: return 1024
        }
    }

    // Qwen exports can retain the config fields after the drafter tensors were stripped.
    static func hasDraft(_ weights: URL) -> Bool {
        guard let data = try? Data(contentsOf: weights.appendingPathComponent("config.json")),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = config["model_type"] as? String,
              type.hasPrefix("qwen3_5") || type.hasPrefix("qwen3_6") else { return false }
        let text = config["text_config"] as? [String: Any] ?? config
        guard (text["mtp_num_hidden_layers"] as? Int ?? 0) > 0,
              let files = try? FileManager.default.contentsOfDirectory(at: weights, includingPropertiesForKeys: nil) else { return false }
        for file in files where file.pathExtension == "safetensors" {
            guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            guard let size = try? handle.read(upToCount: 8), size.count == 8 else { continue }
            let length = size.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).littleEndian }
            guard length > 0, length <= 32 * 1024 * 1024,
                  let header = try? handle.read(upToCount: Int(length)),
                  let tensors = try? JSONSerialization.jsonObject(with: header) as? [String: Any] else { continue }
            if tensors.keys.contains(where: { $0.hasPrefix("mtp.") || $0.contains(".mtp.") }) { return true }
        }
        return false
    }

    static let sizes = [256, 512, 1024]
    static func profile(_ weights: URL) -> URL {
        let process = ProcessInfo.processInfo
        let config = (try? Data(contentsOf: weights.appendingPathComponent("config.json"))) ?? Data()
        let identity = "\(weights.path)|\(process.physicalMemory)|\(process.activeProcessorCount)|\(process.operatingSystemVersionString)"
        let hash = SHA256.hash(data: Data(identity.utf8) + config).map { String(format: "%02x", $0) }.joined()
        return spiceData.appendingPathComponent("Tuning/everyday-" + hash + ".json")
    }

    static func cacheMB(_ weights: URL) -> Int {
        guard let data = try? Data(contentsOf: profile(weights)),
              let size = try? JSONDecoder().decode(Int.self, from: data), sizes.contains(size) else { return 512 }
        return size
    }

    static func choose(_ scores: [Int: Double]) throws -> Int {
        guard let best = scores.values.min(), best > 0,
              let winner = sizes.first(where: { (scores[$0] ?? .infinity) <= best * 1.05 })
        else { throw SpiceError("No valid cache timings.") }
        return winner
    }

    @MainActor static func calibrate(_ weights: URL) async throws {
        guard everydayCacheEnabled, ModelLibrary.everyday.accepts(weights) else {
            throw SpiceError("Select a local MLX model and enable prompt caching first.")
        }
        let model = LocalModel()
        defer { model.stop() }
        var scores: [Int: Double] = [:]
        let prefixes = (0..<3).map { index in
            "Source \(index)\n" + (0..<125).map { "let item\($0) = \(index + $0)" }.joined(separator: "\n")
        }
        for size in sizes {
            model.stop()
            try await model.start(weights, deep: false, ngram: false, cacheMB: size)
            // Warm up all three prefixes, then time two rotations with fresh suffixes.
            var elapsed = 0.0
            for round in 0..<3 {
                for prefix in prefixes {
                    let start = ContinuousClock.now
                    let messages = [["role": "user", "content": prefix + "\nPass \(round). Reply OK."]]
                    _ = try await model.streamCompletion(messages, tools: [], deep: false, outputLimit: 1,
                        reasoning: { _ in }, thinkingBudget: 0, timing: { print($0) })
                    if round > 0 {
                        let duration = start.duration(to: .now).components
                        elapsed += Double(duration.seconds) + Double(duration.attoseconds) / 1e18
                    }
                }
            }
            scores[size] = elapsed
            print("Cache \(size) MB · \(elapsed) seconds")
            fflush(stdout)
        }
        let chosen = try choose(scores)
        let file = profile(weights)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(chosen).write(to: file, options: .atomic)
        print("Saved \(chosen) MB Everyday cache profile.")
    }
}
