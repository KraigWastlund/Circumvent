import AVFoundation
import SwiftUI

/// The composer's video button: hold to record, release to send, slide left to cancel,
/// whatever Live Mode is set to. Asks for the camera and microphone the first time.
struct VideoMessageButton: View {
    let isHolding: Bool
    /// `isHold` is false for VoiceOver, which can't hold: Send or the time limit ends it then.
    let onStart: (_ isHold: Bool) -> Void
    let onHoldChanged: (CGFloat) -> Void
    let onHoldEnded: () -> Void
    let onHoldInterrupted: () -> Void
    /// Permission was just given, which ended the press.
    let onReady: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var showCameraDenied = false
    @State private var isAsking = false

    var body: some View {
        HoldToRecordButton(
            systemImage: "video.fill",
            iconSize: 18,
            label: "Record video message",
            isHolding: isHolding,
            onTap: { press(isHold: false) },
            onHoldBegan: { press(isHold: true) },
            onHoldChanged: onHoldChanged,
            onHoldEnded: onHoldEnded,
            onHoldInterrupted: onHoldInterrupted
        )
        .alert("Camera Access Needed", isPresented: $showCameraDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To record video messages, allow Yak Yak to use the camera in Settings.")
        }
    }

    private func press(isHold: Bool) {
        let camera = CameraPermission.current
        guard camera != .denied else {
            showCameraDenied = true
            return
        }
        guard camera == .undetermined || MicrophonePermission.current == .undetermined else {
            onStart(isHold)
            return
        }
        guard !isAsking else { return }
        isAsking = true
        Task {
            defer { isAsking = false }
            if camera == .undetermined {
                guard await CameraPermission.request() else {
                    showCameraDenied = true
                    return
                }
            }
            // Without the microphone the video just has no sound.
            if MicrophonePermission.current == .undetermined { _ = await MicrophonePermission.request() }
            // The questions ended the press; start fresh on the next one.
            if isHold { onReady() } else { onStart(false) }
        }
    }
}

/// What the camera sees, above the composer while recording, with the button to switch cameras.
struct VideoMessagePreview: View {
    let recorder: VideoMessageRecorder

    var body: some View {
        ZStack {
            Color.black
            if let layer = recorder.previewLayer {
                CameraPreview(layer: layer)
            }
            if recorder.phase == .starting {
                ProgressView().tint(.white)
            }
        }
        .aspectRatio(9 / 16, contentMode: .fit)
        .overlay(alignment: .topLeading) {
            if !recorder.hasSound {
                Label("No sound", systemImage: "mic.slash.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(8)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Button { recorder.switchCamera() } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.55), in: Circle())
                    .padding(8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(recorder.canSwitchCamera ? 1 : 0.5)
            .disabled(!recorder.canSwitchCamera)
            .accessibilityLabel("Switch camera")
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        // Smaller when there is little room, such as over the keyboard on a small iPhone.
        .frame(minHeight: 120, maxHeight: 240)
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
    }
}

/// Replaces the text field while recording a video: time and "Slide to cancel", or a Cancel
/// button when the video button isn't held.
struct VideoRecordingBar: View {
    let recorder: VideoMessageRecorder
    let isHolding: Bool
    /// How far the held button was slid (negative = left).
    let slideOffset: CGFloat
    let slideThreshold: CGFloat
    let onCancel: () -> Void

    @Environment(\.threadSurface) private var surface

    var body: some View {
        HStack(spacing: 10) {
            if !isHolding {
                Button(action: onCancel) {
                    Image(systemName: "trash")
                        .font(.system(size: 17))
                        .foregroundStyle(.red)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Cancel recording")
            }
            RecordingDot()
            Text("\(MediaDuration.label(seconds: recorder.elapsed)) / \(MediaDuration.label(seconds: VideoMessageLimits.maxDuration))")
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 4)
            if isHolding {
                SlideToCancelHint(offset: slideOffset, threshold: slideThreshold)
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 36)
        .background(ThreadGlass.composerFill(on: surface), in: Capsule())
        .accessibilityElement(children: .contain)
    }
}

private struct CameraPreview: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> LayerView { LayerView() }

    func updateUIView(_ view: LayerView, context: Context) { view.show(layer) }

    final class LayerView: UIView {
        private var shown: CALayer?

        func show(_ layer: CALayer) {
            guard shown !== layer else { return }
            shown?.removeFromSuperlayer()
            shown = layer
            self.layer.addSublayer(layer)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shown?.frame = bounds
            CATransaction.commit()
        }
    }
}
