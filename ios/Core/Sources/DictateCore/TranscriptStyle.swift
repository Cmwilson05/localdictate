import Foundation

/// How the transcript is written. Clean drops fillers ("um", "uh") and repeated words; verbatim
/// keeps everything as spoken, false starts included. Each app saves its own choice in its
/// UserDefaults, and the engine reads it each time it transcribes, so a change applies to what is
/// transcribed after it. Clean is the default (user decision 12-09).
public enum TranscriptStyle: String, CaseIterable, Codable, Sendable {
    case clean
    case verbatim

    /// Not "mode": the Mac app clears that old key at launch.
    public static let defaultsKey = "transcriptStyle"

    public var title: String {
        switch self {
        case .clean: return "Clean"
        case .verbatim: return "Verbatim"
        }
    }

    public var summary: String {
        switch self {
        case .clean: return "Leaves out fillers like \"um\" and repeated words."
        case .verbatim: return "Writes everything as spoken, fillers and false starts included."
        }
    }

    public static func load(from defaults: UserDefaults = .standard) -> TranscriptStyle {
        defaults.string(forKey: defaultsKey).flatMap(TranscriptStyle.init(rawValue:)) ?? .clean
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}
