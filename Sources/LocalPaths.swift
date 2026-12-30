import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser
let spiceRoot = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
let localAssets = spiceRoot.appendingPathComponent("Local", isDirectory: true)
let spiceData = configuredPath("SPICE_LOG_DIR") ?? home.appendingPathComponent("Library/Application Support/Spice")
var defaultWeights: URL { ModelLibrary.everyday.selection ?? localAssets }
let voicePython = localAssets.appendingPathComponent("voice/bin/python")
let searchPython = localAssets.appendingPathComponent("SearXNG/venv/bin/python")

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
