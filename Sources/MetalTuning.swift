import Foundation
import CryptoKit
import Metal

/// Explicit, offline calibration. Normal launches only read a validated local profile.
struct MetalTuning: Codable, Equatable {
    var batch = 2048
    var micro = 512
    var threads = 0
    var cache = "q8_0"
    var flash = true

    var arguments: [String] {
        ["-b", String(batch), "-ub", String(micro), "-ctk", cache, "-ctv", cache,
         "-fa", flash ? "on" : "off"] + (threads == 0 ? [] : ["-t", String(threads)])
    }

    static var candidates: [Self] {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        return [Self(), Self(batch: 512, micro: 128), Self(batch: 1024, micro: 256),
                Self(micro: 1024), Self(cache: "f16"), Self(cache: "q4_0"),
                Self(cache: "f16", flash: false)] +
            [4, 6, 8].filter { $0 <= cores }.map { Self(threads: $0) }
    }

    static var server: URL {
        configuredPath("SPICE_LLAMA_SERVER") ?? localAssets.appendingPathComponent("llama/llama-server")
    }

    static func profile(_ weights: URL) -> URL {
        let info = ProcessInfo.processInfo
        var identity = [MTLCreateSystemDefaultDevice()?.name ?? "Mac", String(info.physicalMemory),
                        info.operatingSystemVersionString]
        for file in [weights, server] {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            identity += [file.path, String(values?.fileSize ?? 0),
                         String(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)]
        }
        let hash = SHA256.hash(data: Data(identity.joined(separator: "\n").utf8))
        return spiceData.appendingPathComponent("Tuning").appendingPathComponent(
            hash.map { String(format: "%02x", $0) }.joined() + ".json")
    }

    static func saved(_ weights: URL) -> Self? {
        guard let data = try? Data(contentsOf: profile(weights)),
              let result = try? JSONDecoder().decode(Self.self, from: data),
              candidates.contains(result) else { return nil }
        return result
    }

    static func score(_ data: Data) -> Double? {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        func speed(_ key: String) -> Double? {
            rows.first { ($0[key] as? Int ?? 0) > 0 }?["avg_ts"] as? Double
        }
        guard let prompt = speed("n_prompt"), let decode = speed("n_gen"),
              prompt > 0, decode > 0 else { return nil }
        return 512 / prompt + 128 / decode
    }

    static func tune(_ weights: URL) throws {
        let bench = server.deletingLastPathComponent().appendingPathComponent("llama-bench")
        guard ModelLibrary.deep.accepts(weights), FileManager.default.isExecutableFile(atPath: bench.path) else {
            throw SpiceError("Choose a local GGUF and install llama-bench alongside llama-server.")
        }
        var scores: [(Self, Double)] = []
        for candidate in candidates {
            let job = Process()
            let pipe = Pipe()
            job.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            job.arguments = ["-p", localNetwork, bench.path, "-m", weights.path, "-ngl", "999",
                             "-p", "512", "-n", "128", "-r", "3", "-o", "json"] + candidate.arguments
            job.standardOutput = pipe
            job.standardInput = FileHandle.nullDevice
            try job.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            job.waitUntilExit()
            guard job.terminationReason == .exit else { throw SpiceError("Calibration interrupted.") }
            guard job.terminationStatus == 0, let seconds = score(data) else {
                print("Skipped unsupported configuration", candidate.arguments)
                continue
            }
            scores.append((candidate, seconds))
            print(candidate.arguments, seconds)
        }
        guard scores.count >= 2, let best = scores.min(by: { $0.1 < $1.1 }) else {
            throw SpiceError("Insufficient valid tuning results. Kept the previous settings.")
        }
        let url = profile(weights)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(best.0).write(to: url, options: .atomic)
        print("Saved local tuning profile", best.0.arguments)
    }
}
