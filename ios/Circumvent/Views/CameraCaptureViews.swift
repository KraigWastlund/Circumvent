import PhotosUI
import SwiftUI
import UIKit

/// The composer's + button: photo library, camera, GIF, poll, game, shared lists and formatting in one menu.
struct AttachmentButton: View {
    let chatId: String
    /// Shared with the thread, which holds back voice auto-play while the camera is open.
    @Binding var showCamera: Bool
    /// Something opened from this button is up, so the thread can't open anything itself.
    @Binding var isPresenting: Bool
    /// The draft has formatting, which the message box itself doesn't show.
    let hasFormatting: Bool
    /// A game is being started; another one has to wait.
    let isStartingGame: Bool
    let onPicked: ([PhotosPickerItem]) -> Void
    let onCaptured: (CameraCapture) -> Void
    let onGif: (GifAttachment) -> Void
    let onPoll: () -> Void
    let onGame: (GameMode) -> Void
    let onFormat: () -> Void
    let onError: (String) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(MediaOutbox.self) private var mediaOutbox
    @State private var showLibrary = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showCameraDenied = false
    @State private var showGifPicker = false
    @State private var showLists = false
    /// Enough questions are loaded. Follows the server, so Trivia appears without an app update.
    @State private var isTriviaReady = false

    var body: some View {
        AttachmentMenu(
            hasFormatting: hasFormatting,
            isStartingGame: isStartingGame,
            isTriviaReady: isTriviaReady,
            isFormatLocked: !PlusStore.shared.hasPlus,
            onLibrary: openLibrary,
            onCamera: openCamera,
            onGif: { showGifPicker = true },
            onPoll: onPoll,
            onGame: onGame,
            onLists: { showLists = true },
            onFormat: onFormat
        )
        .equatable()
        .modifier(ComposerButtonBacking())
        .task {
            for await isReady in GameRepository().triviaReadiness() { isTriviaReady = isReady }
        }
        .onChange(of: showLibrary || showCamera || showGifPicker || showLists || showCameraDenied) { _, isUp in
            isPresenting = isUp
        }
        .photosPicker(
            isPresented: $showLibrary,
            selection: $pickerItems,
            // Some may already wait in the message box. 0 would mean no limit.
            maxSelectionCount: max(1, mediaOutbox.roomToStage(in: chatId)),
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            onPicked(items)
        }
        .fullScreenCover(isPresented: $showCamera) {
            MessageCameraPicker(
                onCapture: { capture in
                    showCamera = false
                    if let capture {
                        onCaptured(capture)
                    } else {
                        onError(MediaError.unreadable.localizedDescription)
                    }
                },
                onCancel: { showCamera = false }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showGifPicker) {
            if let client = KlipyClient.shared {
                GifPickerView(client: client, onPicked: onGif)
            }
        }
        .sheet(isPresented: $showLists) {
            NavigationStack {
                SharedListsView(chatId: chatId)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showLists = false }
                        }
                    }
            }
        }
        .alert("Camera Access Needed", isPresented: $showCameraDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To take photos and videos, allow Yak Yak to use the camera in Settings.")
        }
    }

    private func openLibrary() {
        guard mediaOutbox.roomToStage(in: chatId) > 0 else {
            onError("You can send up to \(MediaLimits.maxPicked) photos and videos at a time.")
            return
        }
        showLibrary = true
    }

    /// Asks for the camera first: without access the camera screen is just black.
    private func openCamera() {
        switch CameraPermission.current {
        case .granted:
            presentCamera()
        case .denied:
            showCameraDenied = true
        case .undetermined:
            Task {
                if await CameraPermission.request() {
                    presentCamera()
                } else {
                    showCameraDenied = true
                }
            }
        }
    }

    private func presentCamera() {
        // A playing voice message would end up in the video.
        VoicePlayer.shared.pause()
        showCamera = true
    }
}

/// The + button's menu. Updating a menu while it is open makes iOS fade its items out and in, so
/// this is only updated when something it shows changes, not with every update of the thread.
struct AttachmentMenu: View, Equatable {
    let hasFormatting: Bool
    let isStartingGame: Bool
    /// Without enough questions there is no Trivia. Word Guess is always there.
    let isTriviaReady: Bool
    /// Formatting needs Yak Yak Plus.
    let isFormatLocked: Bool
    // Not compared, so these can be from an earlier update: they must only use state and objects.
    let onLibrary: () -> Void
    let onCamera: () -> Void
    let onGif: () -> Void
    let onPoll: () -> Void
    let onGame: (GameMode) -> Void
    let onLists: () -> Void
    let onFormat: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hasFormatting == rhs.hasFormatting && lhs.isStartingGame == rhs.isStartingGame
            && lhs.isTriviaReady == rhs.isTriviaReady && lhs.isFormatLocked == rhs.isFormatLocked
    }

    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var body: some View {
        Menu {
            Button(action: onLibrary) {
                Label("Photo Library", systemImage: "photo.on.rectangle")
            }
            if cameraAvailable {
                Button(action: onCamera) {
                    Label("Take Photo or Video", systemImage: "camera")
                }
            }
            // Left out until the app has a KLIPY key.
            if KlipyClient.shared != nil {
                Button(action: onGif) {
                    Label("GIF", systemImage: "play.square.stack")
                }
            }
            Button(action: onPoll) {
                Label("Poll", systemImage: "chart.bar.xaxis")
            }
            Menu {
                if isTriviaReady {
                    Menu {
                        ForEach(TriviaLevel.allCases, id: \.self) { level in
                            Button(level.name) { onGame(.trivia(level)) }
                        }
                    } label: {
                        Label(GameMode.trivia(.mixed).previewText, systemImage: GameMode.trivia(.mixed).symbol)
                    }
                }
                Button { onGame(.wordGuess) } label: {
                    Label(GameMode.wordGuess.previewText, systemImage: GameMode.wordGuess.symbol)
                }
                Button { onGame(.gemBlitz) } label: {
                    Label(GameMode.gemBlitz.previewText, systemImage: GameMode.gemBlitz.symbol)
                }
                Button { onGame(.wordHunt) } label: {
                    Label(GameMode.wordHunt.previewText, systemImage: GameMode.wordHunt.symbol)
                }
                Button { onGame(.links) } label: {
                    Label(GameMode.links.previewText, systemImage: GameMode.links.symbol)
                }
                Button { onGame(.sprint2048) } label: {
                    Label(GameMode.sprint2048.previewText, systemImage: GameMode.sprint2048.symbol)
                }
                Button { onGame(.sudokuMini) } label: {
                    Label(GameMode.sudokuMini.previewText, systemImage: GameMode.sudokuMini.symbol)
                }
                Button { onGame(.wordBomb) } label: {
                    Label(GameMode.wordBomb.previewText, systemImage: GameMode.wordBomb.symbol)
                }
                Button { onGame(.quickDraw) } label: {
                    Label(GameMode.quickDraw.previewText, systemImage: GameMode.quickDraw.symbol)
                }
            } label: {
                Label("Game", systemImage: "gamecontroller")
            }
            .disabled(isStartingGame)
            Button(action: onLists) {
                Label("Lists", systemImage: "checklist")
            }
            Button(action: onFormat) {
                Label(
                    hasFormatting ? "Edit Formatting" : "Format Text",
                    systemImage: isFormatLocked ? "lock.fill" : hasFormatting ? "bold.italic.underline" : "textformat"
                )
            }
        } label: {
            Image(systemName: "plus.circle")
                .font(.system(size: 26))
                .frame(width: 36, height: 36)
                .overlay(alignment: .topTrailing) {
                    if hasFormatting { formattingBadge }
                }
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Add photo, GIF, poll, game, list or formatting")
        .accessibilityValue(hasFormatting ? "Draft has formatting" : "")
    }

    /// "Aa" on the + button. Stays inside the button's frame so the menu label doesn't clip it.
    private var formattingBadge: some View {
        Image(systemName: "textformat")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Color.appBackground)
            .padding(.horizontal, 3)
            .frame(height: 14)
            .background(Color.accentColor, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.appBackground, lineWidth: 1))
    }
}

/// The system camera with its Photo / Video switch and its Retake / Use review step.
/// `onCapture` gets nil if the result couldn't be read.
private struct MessageCameraPicker: UIViewControllerRepresentable {
    let onCapture: (CameraCapture?) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        // Assigning a type the device doesn't offer raises an exception.
        let available = UIImagePickerController.availableMediaTypes(for: .camera) ?? []
        let types = CameraCapture.mediaTypes.filter(available.contains)
        if !types.isEmpty { picker.mediaTypes = types }
        picker.videoQuality = .typeHigh
        picker.videoMaximumDuration = CameraCapture.maxVideoSeconds
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onCapture: (CameraCapture?) -> Void
        private let onCancel: () -> Void

        init(onCapture: @escaping (CameraCapture?) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            onCapture(CameraCapture.from(info))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
