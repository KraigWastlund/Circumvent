import CoreImage.CIFilterBuiltins
import UIKit

/// A group's join link, shared as a link or QR code. Opening it only lets someone ask to join.
/// The web page it leads to (firebase/public/join.html) opens the app with `yakyak://join/CODE`.
enum JoinLink {
    static let scheme = "yakyak"
    private static let host = "circumvent-ktw.web.app"

    /// The code is after the #, so it isn't sent to the web server.
    static func url(code: String) -> URL? {
        isValid(code) ? URL(string: "https://\(host)/join#\(code)") : nil
    }

    /// The code in a link that was opened: the app's own kind, or the web address.
    static func code(from url: URL) -> String? {
        let code: String?
        switch url.scheme?.lowercased() {
        case scheme where url.host()?.lowercased() == "join" && url.pathComponents.count == 2:
            code = url.pathComponents[1]
        case "https" where url.host()?.lowercased() == host && url.path() == "/join":
            code = url.fragment()
        default:
            code = nil
        }
        return code.flatMap { isValid($0) ? $0 : nil }
    }

    static func shareText(groupTitle: String?) -> String {
        "Join \(groupTitle.map { "“\($0)”" } ?? "our group") on Yak Yak"
    }

    static func qrCode(for url: URL) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }

    private static func isValid(_ code: String) -> Bool {
        code.wholeMatch(of: /[A-Za-z0-9_-]{22}/) != nil
    }
}

/// What the server says about an opened link.
struct JoinLinkInfo: Decodable, Equatable, Sendable {
    enum Status: String, Decodable, Sendable {
        /// Can ask to join.
        case open
        /// Asked, and nobody has answered yet.
        case requested
        /// Has an invite to accept.
        case invited
        case member
    }

    var status: Status
    var title: String?
    /// Only for members.
    var chatId: String?

    var groupName: String { title.map { "“\($0)”" } ?? "this group" }

    var message: String {
        switch status {
        case .open: return "Someone in the group has to approve you. They'll see your name and photo, not your phone number."
        case .requested: return "You've asked to join. The group shows up in your chats when someone approves you."
        case .invited: return "You're already invited. Tap Join at the top of your chats."
        case .member: return "You're already in this group."
        }
    }
}

enum JoinRequests {
    /// "Pat asked to join", for the bar above the messages.
    static func summary(names: [String]) -> String {
        names.count == 1 ? "\(names[0]) asked to join" : "\(names.count) people asked to join"
    }
}
