import SwiftUI
import UIKit

/// Where a photo's or video's save button goes.
enum SaveButtonPlacement {
    /// Left of the user's own bubbles.
    case before
    /// Right of everything else.
    case after
    /// On the picture's top corner, where nothing fits beside it.
    case onTop
}

/// Saves a photo or video to the photo library: the Save icon, a spinner, then a checkmark.
private struct QuickSaveButton: View {
    let target: MediaViewerTarget
    var isOnPicture = false

    static let size: CGFloat = 32

    @Environment(\.threadSurface) private var surface

    private var phase: MediaQuickSaver.Phase? { MediaQuickSaver.shared.phases[target.id] }

    var body: some View {
        let phase = phase
        Button {
            MediaQuickSaver.shared.save(target)
        } label: {
            ZStack {
                if phase == .saving {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: phase == .saved ? "checkmark" : "square.and.arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        // The save symbol is heavier at the bottom, so it looks low in the circle.
                        .offset(y: phase == .saved ? 0 : -1)
                        .foregroundStyle(isOnPicture || surface.isOverPhoto ? .primary : .secondary)
                }
            }
            .frame(width: Self.size, height: Self.size)
            .background {
                if isOnPicture || surface.isOverPhoto {
                    Circle().fill(.regularMaterial)
                } else {
                    Circle().fill(Color.appSurface)
                }
            }
            // Easier to hit than it looks.
            .contentShape(Circle().inset(by: -6))
            .animation(.easeInOut(duration: 0.2), value: phase)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(for: phase))
        .sensoryFeedback(.success, trigger: phase) { _, phase in phase == .saved }
        .onChange(of: phase) { _, phase in
            if phase == .saved {
                AccessibilityNotification.Announcement("Saved to Photos").post()
            }
        }
    }

    private func label(for phase: MediaQuickSaver.Phase?) -> String {
        let kind = target.kind
        switch phase {
        case nil: return "Save \(kind.noun)"
        case .saving: return "Saving \(kind.noun)"
        case .saved: return "\(kind.previewText) saved"
        }
    }
}

private struct SaveButtonBeside: ViewModifier {
    let target: MediaViewerTarget?
    let placement: SaveButtonPlacement

    func body(content: Content) -> some View {
        if let target {
            if placement == .onTop {
                onTop(content, target)
            } else {
                // On the narrowest screens there is only room on the picture.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        if placement == .before { QuickSaveButton(target: target) }
                        content
                        if placement == .after { QuickSaveButton(target: target) }
                    }
                    onTop(content, target)
                }
            }
        } else {
            content
        }
    }

    private func onTop(_ content: Content, _ target: MediaViewerTarget) -> some View {
        content.overlay(alignment: .topTrailing) {
            QuickSaveButton(target: target, isOnPicture: true)
                .padding(8)
        }
    }
}

extension View {
    /// Adds a save button to a message's photo or video; anything else stays as it is.
    func saveButton(for message: Message, _ placement: SaveButtonPlacement) -> some View {
        modifier(SaveButtonBeside(target: MediaViewerTarget(message: message), placement: placement))
    }

    /// Says why a photo or video couldn't be saved or shared.
    func mediaExportAlert(_ problem: Binding<MediaExporter.Problem?>) -> some View {
        modifier(MediaExportAlert(problem: problem))
    }

    /// Says why a save button didn't work, also after its message has scrolled away.
    func quickSaveAlert() -> some View {
        modifier(QuickSaveAlert())
    }
}

private struct QuickSaveAlert: ViewModifier {
    func body(content: Content) -> some View {
        @Bindable var saver = MediaQuickSaver.shared
        content.mediaExportAlert($saver.problem)
    }
}

private struct MediaExportAlert: ViewModifier {
    @Binding var problem: MediaExporter.Problem?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert(
            problem?.title ?? "",
            isPresented: Binding(
                get: { problem != nil },
                set: { if !$0 { problem = nil } }
            ),
            presenting: problem
        ) { problem in
            if problem == .savingNotAllowed {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { problem in
            Text(problem.message)
        }
    }
}
