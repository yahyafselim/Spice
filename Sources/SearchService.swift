import Foundation

@MainActor
final class SearchService {
    static let port = 8888
    private var supervisor: Process?
    private var control: FileHandle?

    func start() throws {
        if supervisor?.isRunning == true { return }
        stop()
        let fm = FileManager.default
        let runtime = localAssets.appendingPathComponent("SearXNG", isDirectory: true)
        let python = searchPython
        let settings = runtime.appendingPathComponent("settings.yml")
        guard fm.isExecutableFile(atPath: python.path), fm.isReadableFile(atPath: settings.path) else {
            throw SpiceError("Install Spice’s search runtime with setup-research.sh, or paste approved public links.")
        }

        let work = Process()
        let pipe = Pipe()
        work.executableURL = python
        work.arguments = ["-I", "-B", Bundle.main.resourceURL!.appendingPathComponent("search_service.py").path,
                          String(Self.port)]
        work.currentDirectoryURL = runtime
        work.environment = ProcessInfo.processInfo.environment.merging(["SEARXNG_SETTINGS_PATH": settings.path]) { _, value in value }
        work.standardInput = pipe.fileHandleForReading
        let log = runtime.appendingPathComponent("service.log")
        try Data().write(to: log)
        let logOutput = try FileHandle(forWritingTo: log)
        defer { try? logOutput.close(); try? pipe.fileHandleForReading.close() }
        work.standardOutput = logOutput
        work.standardError = logOutput
        try work.run()
        supervisor = work
        control = pipe.fileHandleForWriting
    }

    func prepare(query: String, port: Int) async throws {
        guard port == Self.port, !query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("wikipedia:"),
              !query.split(whereSeparator: \.isWhitespace).contains(where: {
            $0.hasPrefix("https://") || $0.hasPrefix("http://")
        }) else { return }

        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!, timeoutInterval: 1)
        func isReady() async -> Bool {
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
            return String(decoding: data.prefix(16_000), as: UTF8.self).localizedCaseInsensitiveContains("SearXNG")
        }

        if await isReady() { return }
        try start()
        for _ in 0..<24 {
            try Task.checkCancellation()
            if await isReady() { return }
            if supervisor?.isRunning != true { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw SpiceError("Spice could not start SearXNG on port \(port). Check Local/SearXNG/service.log or paste approved links.")
    }

    func stop() {
        try? control?.close()
        control = nil
        supervisor?.waitUntilExit()
        supervisor = nil
    }
}
