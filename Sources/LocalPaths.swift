import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser
let spiceRoot = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
let localAssets = spiceRoot.appendingPathComponent("Local", isDirectory: true)
let spiceData = configuredPath("SPICE_LOG_DIR") ?? home.appendingPathComponent("Library/Application Support/Spice")
let defaultWeights = configuredPath("SPICE_MLX_MODEL") ?? localAssets.appendingPathComponent("Qwen3.5-4B-4bit")
let voicePython = localAssets.appendingPathComponent("voice/bin/python")
let searchPython = localAssets.appendingPathComponent("SearXNG/venv/bin/python")

let museWeights: URL = {
    if let path = configuredPath("SPICE_MUSE_MODEL") { return path }
    let standard = localAssets.appendingPathComponent("Muse.gguf")
    if FileManager.default.isReadableFile(atPath: standard.path) { return standard }
    // Keep working with the filename used by earlier Spice checkouts.
    let legacy = localAssets.appendingPathComponent("Muse-Glimmer-1.5-30B-GSQ-RCO-IQ2_XS.gguf")
    return FileManager.default.isReadableFile(atPath: legacy.path) ? legacy : standard
}()

func configuredPath(_ key: String) -> URL? {
    guard let raw = ProcessInfo.processInfo.environment[key], !raw.isEmpty else { return nil }
    let path = (raw as NSString).expandingTildeInPath
    return path.hasPrefix("/") ? URL(fileURLWithPath: path) : spiceRoot.appendingPathComponent(path)
}

func executable(_ candidates: [URL]) -> URL? {
    candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
}

func workspacePython() -> URL? {
    let defaults = ["/opt/homebrew/bin/python3.14", "/opt/homebrew/bin/python3",
                    "/usr/local/bin/python3", "/usr/bin/python3"].map { URL(fileURLWithPath: $0) }
    return executable([configuredPath("SPICE_PYTHON")].compactMap { $0 } + defaults)
}

func researchPython() -> URL? {
    executable([configuredPath("SPICE_PYTHON"), searchPython, voicePython, workspacePython()].compactMap { $0 })
}
