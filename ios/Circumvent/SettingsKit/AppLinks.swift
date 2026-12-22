import Foundation

/// Chatterific's support, privacy and store links (KTW APPS LLC).
enum AppLinks {
    static let appName = "Chatterific"

    static let supportEmail = "support@ktwappsllc.com"
    static let supportPageURL = URL(string: "https://ktwappsllc.com/support/")!
    static let privacyPolicyURL = URL(string: "https://ktwappsllc.com/privacy/")!

    /// A mail to support with the app name, version and build in the subject.
    static var supportMailURL: URL {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportEmail
        components.queryItems = [URLQueryItem(name: "subject", value: "\(appName) Support \(version) (\(build))")]
        // URLComponents leaves "+" unescaped in queries, which mail clients read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url ?? supportPageURL
    }

    /// Chatterific's numeric App Store id. Nil until the app is on the App Store; Share then sends the
    /// invitation text without a link, and Rate Chatterific stays hidden.
    static let appStoreID: String? = nil

    static var writeReviewURL: URL? {
        appStoreID.flatMap { URL(string: "https://apps.apple.com/app/id\($0)?action=write-review") }
    }
}
