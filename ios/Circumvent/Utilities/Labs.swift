import SwiftUI

/// Something to try out in Settings > Labs, as a list of choices.
///
/// To add one: make an enum like `ComposerRecordLayout`, add it to `Labs.flags`, and read it with
/// `@LabsStorage`. Keys and raw values are saved on the device, so don't change them.
protocol LabsFlag: RawRepresentable, CaseIterable, Hashable where RawValue == String {
    static var key: String { get }
    static var title: String { get }
    static var defaultChoice: Self { get }
    var title: String { get }
    var detail: String { get }
}

extension LabsFlag {
    static var storageKey: String { "labs.flag.\(key)" }
}

enum Labs {
    /// The rows of the section, in order.
    static let flags: [any LabsFlag.Type] = [ComposerRecordLayout.self]

    static let unlockedKey = "labs.unlocked"
    /// Taps on the version at the bottom of Settings that show the section for good.
    static let tapsToUnlock = 7

    /// `isTestBuild` is true in Debug and TestFlight builds, and nil until that is known.
    static func isVisible(isTestBuild: Bool?, isUnlocked: Bool) -> Bool {
        isTestBuild == true || isUnlocked
    }

    /// Whoever moves from TestFlight to the App Store version gets the defaults back, as the
    /// section to change them is gone. Until the build is known, the saved choice counts, so that
    /// testers don't see it change right after launch.
    static func usesSavedChoices(isTestBuild: Bool?, isUnlocked: Bool) -> Bool {
        isTestBuild != false || isUnlocked
    }
}

/// How voice and video messages are recorded from the message box.
enum ComposerRecordLayout: String, LabsFlag {
    case fiveButtons = "five"
    case fourButtons = "four"

    static let key = "composerLayout"
    static let title = "Composer Mic & Video Layout"
    static let defaultChoice = ComposerRecordLayout.fiveButtons

    var title: String {
        switch self {
        case .fiveButtons: return "5 buttons"
        case .fourButtons: return "4 buttons"
        }
    }

    var detail: String {
        switch self {
        case .fiveButtons: return "Separate mic and video buttons."
        case .fourButtons: return "One button that opens into mic and camera."
        }
    }
}

/// The choice that applies on this device.
@MainActor
@propertyWrapper
struct LabsStorage<Flag: LabsFlag>: DynamicProperty {
    @AppStorage private var saved: Flag
    @AppStorage private var isUnlocked: Bool

    init(store: UserDefaults? = nil) {
        _saved = AppStorage(wrappedValue: Flag.defaultChoice, Flag.storageKey, store: store)
        _isUnlocked = AppStorage(wrappedValue: false, Labs.unlockedKey, store: store)
    }

    var wrappedValue: Flag {
        Labs.usesSavedChoices(isTestBuild: PlusStore.shared.isTestBuild, isUnlocked: isUnlocked)
            ? saved : Flag.defaultChoice
    }
}
