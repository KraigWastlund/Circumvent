import SwiftUI

/// One composer button for voice and video messages; see `RecordPicker`. What is recorded and
/// sent is up to the thread, as with the separate buttons.
struct RecordPickerButton: View {
    let mode: VoiceRecordingMode
    /// A recording runs while the finger is down.
    let isHolding: Bool
    let onOpen: () -> Void
    /// `isHold` is false for a tap: Send or Cancel ends it then.
    let onStart: (_ choice: RecordPicker.Choice, _ isHold: Bool) -> Void
    /// How far the finger slid since the recording started.
    let onHoldChanged: (CGFloat) -> Void
    let onHoldEnded: () -> Void
    let onHoldInterrupted: () -> Void
    /// The finger was lifted without choosing, or permission was just given, which ended the hold.
    let onHint: () -> Void

    @State private var picker = RecordPicker()
    @State private var frame = CGRect.zero
    @GestureState private var pressing = false

    var body: some View {
        VideoMessageAccess(onStart: { onStart(.video, $0) }, onReady: onHint) { startVideo in
            button(start: { choice, isHold in
                if choice == .video { startVideo(isHold) } else { onStart(.voice, isHold) }
            })
        }
        // Over the message box and Send.
        .zIndex(1)
    }

    private func button(start: @escaping (RecordPicker.Choice, Bool) -> Void) -> some View {
        Group {
            switch mode {
            case .tapToggle:
                Button(action: open) { icon }
            case .holdToRecord:
                icon
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                    .gesture(hold)
                    .accessibilityElement()
                    .accessibilityAddTraits(.isButton)
                    // VoiceOver can't hold and slide; there it is a tap, one of the two, and Send.
                    .accessibilityAction { open() }
            }
        }
        .accessibilityLabel("Record voice or video message")
        .accessibilityHint("Opens a choice of microphone and camera")
        .accessibilityAction(named: "Record voice message") { choose(.voice, start: start) }
        .accessibilityAction(named: "Record video message") { choose(.video, start: start) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .overlay {
            if picker.phase == .open {
                // A tap anywhere else only closes it.
                Color.clear
                    .frame(width: 5000, height: 5000)
                    .contentShape(Rectangle())
                    .onTapGesture { picker.close() }
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .top) {
            ZStack {
                if isShown {
                    RecordChoices(picker: picker) { choose($0, start: start) }
                        .transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
                }
            }
            .fixedSize()
            .alignmentGuide(.top) { $0[.bottom] + RecordPicker.gap }
            .animation(.easeOut(duration: 0.15), value: isShown)
            .accessibilityAction(.escape) { picker.close() }
        }
        .onChange(of: pressing) { _, isPressing in
            if !isPressing { holdStopped() }
        }
        .sensoryFeedback(.selection, trigger: picker.resting) { _, new in new != nil }
        .task(id: picker.resting) {
            guard picker.resting != nil else { return }
            try? await Task.sleep(for: RecordPicker.restTime)
            guard !Task.isCancelled, let choice = picker.choose() else { return }
            start(choice, true)
        }
    }

    private var icon: some View {
        RecordButtonIcon(systemImage: "video.and.waveform.fill", size: 18)
    }

    /// Not once the recording was sent or cancelled under the finger.
    private var isShown: Bool {
        switch picker.phase {
        case .closed: return false
        case .open, .held: return true
        case .chosen: return isHolding
        }
    }

    private func open() {
        onOpen()
        picker.open()
    }

    private func choose(_ choice: RecordPicker.Choice, start: (RecordPicker.Choice, Bool) -> Void) {
        picker.close()
        start(choice, false)
    }

    private var hold: some Gesture {
        // Global space: the composer can move while the finger is down.
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($pressing) { _, state, _ in state = true }
            .onChanged { value in
                if picker.phase == .closed || picker.phase == .open {
                    onOpen()
                    picker.press()
                }
                picker.move(x: value.location.x - frame.midX, above: frame.minY - value.location.y)
                if picker.phase == .chosen { onHoldChanged(picker.slide) }
            }
            .onEnded { _ in
                let phase = picker.phase
                picker.close()
                if phase == .chosen { onHoldEnded() } else { onHint() }
            }
    }

    /// The system cancelled the hold (incoming call, app switch, Control Center…).
    private func holdStopped() {
        // A normal release comes first and has closed the picker by then.
        DispatchQueue.main.async {
            guard picker.phase == .held || picker.phase == .chosen else { return }
            picker.close()
            onHoldInterrupted()
        }
    }
}

/// The microphone and the camera. While a held one records, only that one, still under the finger.
private struct RecordChoices: View {
    let picker: RecordPicker
    let onChoose: (RecordPicker.Choice) -> Void

    private var isRecording: Bool { picker.phase == .chosen }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(RecordPicker.Choice.allCases, id: \.self) { choice in
                Button { onChoose(choice) } label: { icon(choice) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice == .voice ? "Record voice message" : "Record video message")
                    // Keeps its place, so that nothing moves under the finger.
                    .opacity(isRecording && picker.choice != choice ? 0 : 1)
            }
        }
        .padding(4)
        .background {
            Capsule()
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
                .opacity(isRecording ? 0 : 1)
        }
        // Where the finger is doesn't depend on the language.
        .environment(\.layoutDirection, .leftToRight)
        // A held finger belongs to the button below.
        .allowsHitTesting(picker.phase == .open)
        .accessibilityElement(children: .contain)
        .accessibilityHidden(picker.phase != .open)
    }

    private func icon(_ choice: RecordPicker.Choice) -> some View {
        let isOn = picker.choice == choice
        return Image(systemName: choice == .voice ? "mic.fill" : "video.fill")
            .font(.system(size: 22))
            .foregroundStyle(isOn ? (isRecording ? Color.white : .onAccentFill) : .accentColor)
            .frame(width: RecordPicker.choiceSize, height: RecordPicker.choiceSize)
            .background(isOn ? (isRecording ? Color.red : .accentFill) : .clear, in: Circle())
            .contentShape(Circle())
            .scaleEffect(isOn ? 1.15 : 1)
            .animation(.easeOut(duration: 0.12), value: isOn)
    }
}
