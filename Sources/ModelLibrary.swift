import Foundation

enum ModelLibrary: CaseIterable {
    case everyday, deep

    var key: String { self == .deep ? "spiceDeepWeights" : "spiceEverydayWeights" }
    var title: String { self == .deep ? "Deep Thinking · GGUF" : "Everyday · MLX" }
    var configured: URL? {
        configuredPath(self == .deep ? "SPICE_MUSE_MODEL" : "SPICE_MLX_MODEL")
    }

    func accepts(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: url.path) else { return false }
        if self == .deep {
            let name = url.lastPathComponent.lowercased()
            guard name.hasSuffix(".gguf"), !name.contains("mmproj"),
                  !name.hasPrefix("ggml-vocab-"),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
            if name.range(of: #"-\d{5}-of-\d{5}\.gguf$"#, options: .regularExpression) != nil {
                return name.contains("-00001-of-")
            }
            return true
        }
        guard fm.isReadableFile(atPath: url.appendingPathComponent("config.json").path),
              let files = try? fm.contentsOfDirectory(atPath: url.path) else { return false }
        return files.contains { $0.hasSuffix(".safetensors") || $0.hasSuffix(".npz") }
    }

    func discover(in root: URL, extras: [URL] = []) -> [URL] {
        let fm = FileManager.default
        let models = root.appendingPathComponent("Models", isDirectory: true)
        var candidates = extras + ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                              options: .skipsHiddenFiles)) ?? [])
        if let entries = fm.enumerator(at: models, includingPropertiesForKeys: [.isDirectoryKey],
                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let url as URL in entries {
                if url.pathExtension.lowercased() == "gguf" || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    candidates.append(url)
                }
            }
        }
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.path).inserted && accepts($0) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    var saved: URL? {
        UserDefaults.standard.string(forKey: key).map { URL(fileURLWithPath: $0) }
    }

    var choices: [URL] {
        discover(in: localAssets, extras: [saved, configured].compactMap { $0 })
    }

    var selection: URL? {
        if let saved, accepts(saved) { return saved }
        if let configured, accepts(configured) { return configured }
        return choices.first
    }

    func requireSelection() throws -> URL {
        guard let url = selection else {
            throw SpiceError("Choose a model under Workspace and models → \(title), or add compatible weights to Local/Models.")
        }
        return url
    }
}
