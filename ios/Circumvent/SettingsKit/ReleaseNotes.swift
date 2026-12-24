import Foundation

/// The running app's version and build number.
enum AppVersion {
    static var version: String { info("CFBundleShortVersionString") }
    static var build: String { info("CFBundleVersion") }

    /// "1.0 (16)"
    static var display: String { "\(version) (\(build))" }

    private static func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }
}

/// One build's entry in Settings > What's New.
struct ReleaseNote: Decodable, Identifiable, Equatable {
    let build: Int
    let version: String
    /// The day the build went to TestFlight, as "yyyy-MM-dd".
    let date: String
    /// Short, plain notes for users. Tester steps belong only in TestFlight's "What to Test".
    let notes: String

    var id: Int { build }

    /// The date at local midnight, so every time zone shows the same day.
    var day: Date? {
        try? Date(date, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }
}

/// The log behind Settings > What's New, bundled as ReleaseNotes.json.
/// Add each new build there in the same change that bumps the build number (see README).
enum ReleaseNotes {
    /// Every build's notes, newest first.
    static let all: [ReleaseNote] = {
        do {
            guard let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try decode(Data(contentsOf: url))
        } catch {
            AppDiagnostics.log.error("release notes: failed to load", category: .ui)
            return []
        }
    }()

    static func decode(_ data: Data) throws -> [ReleaseNote] {
        try JSONDecoder().decode([ReleaseNote].self, from: data).sorted { $0.build > $1.build }
    }
}
