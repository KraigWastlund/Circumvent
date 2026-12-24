import SwiftUI

/// Light, dark, or whatever the device uses. Saved on this device only.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let storageKey = "appearance"

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

extension View {
    /// Applies the saved appearance to the whole window this view is in.
    func appliesAppAppearance(store: UserDefaults? = nil) -> some View {
        modifier(AppAppearanceModifier(store: store))
    }
}

private struct AppAppearanceModifier: ViewModifier {
    @AppStorage private var appearance: AppAppearance

    init(store: UserDefaults?) {
        _appearance = AppStorage(wrappedValue: .system, AppAppearance.storageKey, store: store)
    }

    func body(content: Content) -> some View {
        content.background(WindowInterfaceStyle(style: appearance.interfaceStyle))
    }
}

/// Sets the style on the window rather than with `preferredColorScheme`, so sheets that are already
/// open and UIKit pickers change too, and going back to System takes effect right away.
private struct WindowInterfaceStyle: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> StyleView {
        let view = StyleView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: StyleView, context: Context) {
        view.style = style
    }

    final class StyleView: UIView {
        var style: UIUserInterfaceStyle = .unspecified {
            didSet { apply() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }
}
