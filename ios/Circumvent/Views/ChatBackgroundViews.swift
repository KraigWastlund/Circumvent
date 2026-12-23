import SwiftUI

/// The chat's background image, filling the screen behind the thread, bars and keyboard.
struct ChatBackgroundView: View {
    let image: UIImage
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Color.clear
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            // Easier on the eyes in dark mode.
            .overlay(Color.black.opacity(colorScheme == .dark ? ThreadGlass.darkModeDimming : 0))
            .clipped()
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Puts the chat's background image behind the thread and switches messages to their
/// see-through look. `image` is nil until it has loaded.
struct ChatBackgroundLayer: ViewModifier {
    let isSet: Bool
    let image: UIImage?

    func body(content: Content) -> some View {
        content
            .environment(\.threadSurface, isSet ? .photo : .plain)
            .background {
                if isSet, let image {
                    ChatBackgroundView(image: image)
                } else {
                    Color.appBackground.ignoresSafeArea()
                }
            }
            .toolbarBackground(isSet ? .visible : .automatic, for: .navigationBar)
    }
}

/// See-through backing for a message over a background image, with an optional edge in the
/// sender's profile color.
struct ThreadPanelBackground: View {
    var tintHex: String? = nil
    var edgeWidth: CGFloat = 0
    var cornerRadius: CGFloat = 14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(ThreadGlass.panel(tintHex: tintHex))
            .overlay(alignment: .leading) {
                if let tintHex, edgeWidth > 0 {
                    AvatarPalette.color(from: tintHex).frame(width: edgeWidth)
                }
            }
            .clipShape(shape)
    }
}

/// A shadow only around a shape. A normal shadow would show through a see-through fill.
struct OuterShadow: View {
    let cornerRadius: CGFloat
    let opacity: Double
    let radius: CGFloat
    var x: CGFloat = 0
    let y: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(.black.opacity(opacity))
            .blur(radius: radius)
            .offset(x: x, y: y)
            .overlay { shape.fill(.black).blendMode(.destinationOut) }
            .compositingGroup()
    }
}

/// Backs small print that sits directly on the background image; does nothing elsewhere.
struct PhotoChip: ViewModifier {
    @Environment(\.threadSurface) private var surface

    func body(content: Content) -> some View {
        if surface == .photo {
            content
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background { ThreadPanelBackground(cornerRadius: 10) }
        } else {
            content
        }
    }
}

/// The bar behind the message box, down to the bottom of the screen and behind the keyboard.
/// Over a background image it is a light tint that the photo shows through sharply. Not a material:
/// even the thinnest one blurs away a photo's detail in a strip this short, which looks solid.
/// Everything on the bar has its own more solid backing. Without an image there is no bar.
struct ComposerBarBackground: View {
    @Environment(\.threadSurface) private var surface

    var body: some View {
        if surface.isOverPhoto {
            Color.appBackground.opacity(ThreadGlass.barOpacity).ignoresSafeArea(edges: .bottom)
        }
    }
}

/// Keeps a button next to the message box readable on the see-through bar, whatever photo is
/// behind it. Does nothing without a background image.
struct ComposerButtonBacking: ViewModifier {
    var diameter: CGFloat = 36
    var isOn = true
    @Environment(\.threadSurface) private var surface

    func body(content: Content) -> some View {
        content.background {
            if isOn, surface.isOverPhoto {
                Circle()
                    .fill(ThreadGlass.composerFill(on: surface))
                    .frame(width: diameter, height: diameter)
            }
        }
    }
}

/// "Background" rows for the Chat info / Group info screen.
struct ChatBackgroundSection: View {
    let chatId: String
    let backgroundPath: String?
    let isSaving: Bool
    let errorMessage: String?
    /// Without Yak Yak Plus, `onChoose` opens the paywall. Removing stays free, so nobody is
    /// stuck with a photo someone else in the chat chose.
    let isLocked: Bool
    /// Opens the photo library. The screen presents it, not this row: with a `PhotosPicker`
    /// in the list, the app froze while building the library and iOS closed it.
    let onChoose: () -> Void
    let onRemove: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        Section {
            Button(action: onChoose) {
                HStack {
                    Label(
                        backgroundPath == nil ? "Choose Background" : "Change Background",
                        systemImage: "photo"
                    )
                    Spacer()
                    if isSaving {
                        ProgressView()
                    } else if isLocked {
                        PlusLock()
                    } else if backgroundPath != nil, let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 36, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .accessibilityHidden(true)
                    }
                }
            }
            if backgroundPath != nil {
                Button("Remove Background", role: .destructive, action: onRemove)
            }
        } header: {
            Text("Background")
        } footer: {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            } else {
                Text("Everyone in this chat sees the same background.")
                    .foregroundStyle(Color.smallPrint)
            }
        }
        .disabled(isSaving)
        .task(id: backgroundPath) {
            guard let backgroundPath else { return }
            let image = await ChatBackgroundStore.shared.image(for: backgroundPath, chatId: chatId)
            if !Task.isCancelled { thumbnail = image }
        }
    }
}
