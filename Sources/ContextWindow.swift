import Foundation

enum ContextMode: String, CaseIterable {
    case auto, efficient, balanced, extended, maximum

    static func key(deep: Bool) -> String {
        deep ? "spiceDeepContext" : "spiceEverydayContext"
    }

    static func current(deep: Bool, defaults: UserDefaults = .standard) -> Self {
        let mode = Self(rawValue: defaults.string(forKey: key(deep: deep)) ?? "") ?? .balanced
        return deep && mode == .maximum ? .extended : mode
    }

    func resolve(deep: Bool, gib: Int, pressure: Int32) -> ContextWindow {
        switch self {
        case .efficient: return .efficient
        case .balanced: return .balanced
        case .extended: return .extended
        case .maximum: return deep ? .extended : .maximum
        case .auto:
            // macOS pressure levels: normal 1, warning 2, critical 4.
            if pressure >= 2 || gib < (deep ? 16 : 12) { return .efficient }
            guard pressure == 1 else { return .balanced }
            if gib >= 24 { return deep ? .extended : .maximum }
            return !deep && gib >= 16 ? .extended : .balanced
        }
    }

    static func window(deep: Bool) -> ContextWindow {
        var level: Int32 = 0
        var size = MemoryLayout.size(ofValue: level)
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) != 0 { level = 0 }
        return current(deep: deep).resolve(deep: deep,
            gib: Int(ProcessInfo.processInfo.physicalMemory >> 30), pressure: level)
    }
}

enum ContextWindow: Int, CaseIterable {
    case efficient = 1, balanced, extended, maximum
    var tokens: Int { 16_384 * rawValue }
    var historyBytes: Int { 24_000 * rawValue }
    var recentCount: Int { 12 * rawValue }
    var messageBytes: Int { 1000 * rawValue }
    var summaryBytes: Int { 4000 * rawValue }
    var generalRecallBytes: Int { 4096 * rawValue }
    var documentCharacters: Int { 8000 * rawValue }
    var pageCharacters: Int { 4000 * rawValue }
    var promptCharacters: Int { 14_000 * rawValue }
    var headroom: Int { tokens / 8 }
    func inputLimit(toolReasoning: Bool) -> Int { tokens - headroom * (toolReasoning ? 2 : 1) }
    func capped(deep: Bool) -> Self { deep && self == .maximum ? .extended : self }
}
