import SwiftUI
import UIKit

/// A photo picked as a chat background, ready to upload.
struct PickedBackground: Identifiable, Sendable {
    let id = UUID()
    let jpeg: Data
    let image: UIImage
}

/// Names and colors for the sample chat over the photo.
struct BackgroundSample: Equatable {
    var title: String
    var otherName: String
    var otherColorHex: String
    var otherTextColorHex: String?
    var myColorHex: String?
    var myTextColorHex: String?
}

/// A screen the background can be shown on, in points.
struct BackgroundScreen: Equatable, Identifiable {
    var name: String
    var size: CGSize
    /// Status bar and home indicator.
    var top: CGFloat
    var bottom: CGFloat
    /// Width of the chat list next to the thread on iPad.
    var sidebar: CGFloat = 0

    var id: String { name }

    static let sidebarWidth: CGFloat = 340

    static let samples = [
        BackgroundScreen(name: "Small iPhone", size: CGSize(width: 375, height: 667), top: 20, bottom: 0),
        BackgroundScreen(name: "Large iPhone", size: CGSize(width: 440, height: 956), top: 62, bottom: 34),
        BackgroundScreen(
            name: "iPad", size: CGSize(width: 1032, height: 1376), top: 24, bottom: 20, sidebar: sidebarWidth
        ),
        BackgroundScreen(
            name: "iPad Sideways", size: CGSize(width: 1376, height: 1032), top: 24, bottom: 20, sidebar: sidebarWidth
        ),
    ]

    /// The thread on this device: the whole window, or what the chat list leaves of it.
    static func current(window: CGSize, insets: EdgeInsets, isPad: Bool, isWide: Bool) -> BackgroundScreen {
        let sidebar = isPad && isWide ? sidebarWidth : 0
        return BackgroundScreen(
            name: "This device",
            size: CGSize(width: max(1, window.width - sidebar), height: max(1, window.height)),
            top: insets.top,
            bottom: insets.bottom
        )
    }
}

/// Shown after picking a background: drag and pinch the photo on this device's screen, with
/// live previews of other screen sizes. Reports the chosen area; nil if it was left centered.
struct BackgroundPositionView: View {
    let image: UIImage
    let sample: BackgroundSample
    let onCancel: () -> Void
    let onConfirm: (BackgroundArea?) -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var area: BackgroundArea?

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let window = CGSize(
                width: geometry.size.width + insets.leading + insets.trailing,
                height: geometry.size.height + insets.top + insets.bottom
            )
            let screen = BackgroundScreen.current(
                window: window,
                insets: insets,
                isPad: UIDevice.current.userInterfaceIdiom == .pad,
                isWide: horizontalSizeClass == .regular
            )
            // iPhone on its side: no room for the previews under the photo.
            let isShort = window.height < 500
            let layout = isShort ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
            NavigationStack {
                layout {
                    BackgroundCanvas(image: image, sample: sample, screen: screen, area: $area)
                    VStack(spacing: 8) {
                        HStack(alignment: .bottom, spacing: 12) {
                            ForEach(BackgroundScreen.samples) { other in
                                preview(other, height: isShort ? 90 : min(150, window.height * 0.15))
                            }
                        }
                        Text("Drag to move, pinch to zoom.")
                            .font(.footnote)
                            .foregroundStyle(Color.smallPrint)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .appScreenBackground()
                .navigationTitle("Move and Scale")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Set") { onConfirm(area) }
                            .accessibilityLabel("Set background")
                    }
                }
            }
        }
    }

    /// Sized so all four fit side by side on the narrowest iPhone.
    private func preview(_ screen: BackgroundScreen, height: CGFloat) -> some View {
        let longest: CGFloat = 1376
        // iPhones are drawn larger than to scale; next to an iPad they would be tiny.
        let scale = (screen.sidebar > 0 ? height * 0.8 : height) / (screen.sidebar > 0 ? longest : 956)
        return VStack(spacing: 4) {
            BackgroundScreenPreview(image: image, area: area, sample: sample, screen: screen, scale: scale)
            Text(screen.name)
                .font(.caption2)
                .foregroundStyle(Color.smallPrint)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .frame(width: max(64, screen.size.width * scale))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: \(screen.name)")
    }
}

/// This device's screen, as large as fits, where the photo is dragged and zoomed.
private struct BackgroundCanvas: View {
    let image: UIImage
    let sample: BackgroundSample
    let screen: BackgroundScreen
    @Binding var area: BackgroundArea?

    /// What the screen showed when the current gesture began.
    @State private var start: BackgroundArea?
    /// Turns off by itself, also when the system cancels the gesture.
    @GestureState private var isMoving = false

    var body: some View {
        GeometryReader { geometry in
            let scale = max(0.01, min(
                geometry.size.width / screen.size.width, geometry.size.height / screen.size.height
            ))
            let shown = CGSize(width: screen.size.width * scale, height: screen.size.height * scale)
            BackgroundScreenPreview(image: image, area: area, sample: sample, screen: screen, scale: scale)
                .overlay { Color.clear.contentShape(Rectangle()).gesture(
                    MagnifyGesture(minimumScaleDelta: 0)
                        .simultaneously(with: DragGesture(minimumDistance: 1))
                        .updating($isMoving) { _, isMoving, _ in isMoving = true }
                        .onChanged { value in
                            let start = self.start ?? visibleArea
                            self.start = start
                            let translation = value.second?.translation ?? .zero
                            let anchor = value.first?.startAnchor ?? .center
                            area = start.moved(
                                magnification: Double(value.first?.magnification ?? 1),
                                anchor: CGPoint(x: anchor.x, y: anchor.y),
                                translation: CGSize(
                                    width: translation.width / shown.width,
                                    height: translation.height / shown.height
                                ),
                                photo: image.size,
                                screen: screen.size
                            )
                        }
                ) }
                .onChange(of: isMoving) { _, isMoving in
                    if !isMoving { start = nil }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Background on this device. Pinch to zoom, drag to move.")
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private var visibleArea: BackgroundArea {
        area?.visible(photo: image.size, screen: screen.size) ?? .centered(photo: image.size, screen: screen.size)
    }
}

/// A chat on `screen`, laid out at full size and drawn at `scale`, so the bars and messages
/// cover as much of the photo as they really do.
struct BackgroundScreenPreview: View {
    let image: UIImage
    let area: BackgroundArea?
    let sample: BackgroundSample
    let screen: BackgroundScreen
    let scale: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(6, 40 * scale), style: .continuous)
        ZStack {
            ChatBackgroundPhoto(image: image, area: area, coveredLeft: screen.sidebar)
            HStack(spacing: 0) {
                if screen.sidebar > 0 {
                    SampleChatList().frame(width: screen.sidebar)
                }
                SampleThread(sample: sample, top: screen.top, bottom: screen.bottom, hasBack: screen.sidebar == 0)
            }
            // The photo is placed from the left, so the list has to be there too.
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(width: screen.size.width, height: screen.size.height)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: screen.size.width * scale, height: screen.size.height * scale, alignment: .topLeading)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color(.separator), lineWidth: 1) }
        .allowsHitTesting(false)
    }
}

/// Stands in for the iPad chat list.
private struct SampleChatList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(0..<6, id: \.self) { _ in
                HStack(spacing: 12) {
                    Circle().frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule().frame(width: 120, height: 12)
                        Capsule().frame(width: 200, height: 10)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color(.systemGray4))
        .padding(.top, 90)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { Color.appBackground }
    }
}

/// The top bar, a few messages and the message box, as the thread draws them over a photo.
private struct SampleThread: View {
    let sample: BackgroundSample
    let top: CGFloat
    let bottom: CGFloat
    /// Not next to the iPad chat list.
    let hasBack: Bool

    private static let sent = Date()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if hasBack { Image(systemName: "chevron.backward") }
                Spacer()
                Text("Info")
            }
            .foregroundStyle(Color.accentColor)
            .overlay {
                Text(sample.title)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 48)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .padding(.top, top)
            .background { Rectangle().fill(.bar) }

            Spacer(minLength: 0)
            VStack(spacing: 12) {
                bubble("Look at this photo!", isMine: false)
                bubble("I love it. Let's make it our background.", isMine: true)
                bubble("Yes! Everyone will see it.", isMine: false)
            }
            .padding(12)

            composer
        }
        .environment(\.threadSurface, .photo)
        // Very large text would leave nothing of the photo to see.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func bubble(_ text: String, isMine: Bool) -> some View {
        MessageBubbleView(
            message: Message(
                id: text, chatId: "", senderId: isMine ? "me" : "other", type: .text, text: text, createdAt: Self.sent
            ),
            isOutgoing: isMine,
            senderName: isMine ? "" : sample.otherName,
            showSenderName: false,
            now: Self.sent,
            senderAvatar: isMine ? nil : MessageSenderAvatar(name: sample.otherName, colorHex: sample.otherColorHex),
            bubbleColorHex: isMine ? sample.myColorHex : sample.otherColorHex,
            bubbleTextColorHex: isMine ? sample.myTextColorHex : sample.otherTextColorHex
        )
    }

    private var composer: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle")
                .font(.system(size: 26))
                .frame(width: 36, height: 36)
                .modifier(ComposerButtonBacking())
            Text("Message")
                .foregroundStyle(Color.smallPrint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ThreadGlass.composerFill(on: .photo))
                }
            Image(systemName: "mic.fill")
                .font(.system(size: 20))
                .frame(width: 32, height: 36)
                .modifier(ComposerButtonBacking())
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 30))
                .frame(height: 36)
        }
        .foregroundStyle(Color.accentColor)
        .padding(10)
        .padding(.bottom, bottom)
        // The color of `ComposerBarBackground`, which would grow into the real safe area.
        .background { Color.appBackground.opacity(ThreadGlass.barOpacity) }
    }
}
