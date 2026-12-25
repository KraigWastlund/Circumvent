import SwiftUI

/// Bar waveform. Bars left of `progress` (0...1) are drawn solid, the rest faded.
struct VoiceWaveformView: View {
    let levels: [Float]
    var progress: Double = 0
    var color: Color = .primary
    var barWidth: CGFloat = 2.5
    var spacing: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let count = max(1, Int((size.width + spacing) / (barWidth + spacing)))
            let bars = levels.isEmpty
                ? Array(repeating: Float(0.15), count: count)
                : VoiceWaveform.resample(levels, to: count)
            let playedUpTo = size.width * min(max(progress, 0), 1)
            for (index, level) in bars.enumerated() {
                let x = CGFloat(index) * (barWidth + spacing)
                let height = max(3, size.height * CGFloat(level))
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                let played = x + barWidth / 2 <= playedUpTo && progress > 0
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .color(played ? color : color.opacity(0.35))
                )
            }
        }
        .accessibilityHidden(true)
    }
}

/// Play button, waveform (tap or drag to seek), duration, unplayed dot, and the
/// 1x / 1.5x / 2x speed toggle. Used by every thread style.
struct VoiceMessageBubble: View {
    let message: Message
    var currentUid: String = ""
    var background: Color = Color.appSurface
    /// See-through pill over a chat background image; nil uses `background`, which always
    /// colors the icons cut out of `foreground`.
    var fill: Color? = nil
    var foreground: Color = .primary
    /// Compact thread style: a smaller pill.
    var compact = false
    var onLongPress: () -> Void = {}

    /// Live scrub position while dragging the waveform.
    @State private var scrubFraction: Double?
    @GestureState private var isDragging = false

    private var player: VoicePlayer { .shared }
    private var waveformWidth: CGFloat { compact ? 120 : 150 }

    var body: some View {
        let isCurrent = player.currentId == message.id
        let duration = isCurrent && player.duration > 0 ? player.duration : (message.durationSeconds ?? 0)
        let position: Double = {
            if let scrubFraction { return scrubFraction * duration }
            return isCurrent ? player.currentTime : 0
        }()
        let fraction = duration > 0 ? min(max(position / duration, 0), 1) : 0

        HStack(spacing: compact ? 8 : 10) {
            playButton(isCurrent: isCurrent)
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                VoiceWaveformView(levels: message.waveform ?? [], progress: fraction, color: foreground)
                    .frame(width: waveformWidth, height: compact ? 18 : 24)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { location in
                        seek(to: Double(location.x / waveformWidth), isCurrent: isCurrent)
                    }
                    .simultaneousGesture(scrubGesture(isCurrent: isCurrent))
                    .keepsSidewaysDrags()
                    .accessibilityElement()
                    .accessibilityLabel("Playback position")
                    .accessibilityValue("\(MediaDuration.label(seconds: position)) of \(MediaDuration.label(seconds: duration))")
                    .accessibilityAdjustableAction { direction in
                        guard duration > 0 else { return }
                        let step = min(1, 5 / duration)
                        let target = direction == .increment ? fraction + step : fraction - step
                        seek(to: target, isCurrent: isCurrent)
                    }
                HStack(spacing: 6) {
                    Text(MediaDuration.label(seconds: (isCurrent || scrubFraction != nil) ? position : duration))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(foreground)
                    if player.isUnplayed(message, currentUid: currentUid) {
                        Circle()
                            .fill(foreground)
                            .frame(width: 6, height: 6)
                            .accessibilityLabel("Not played")
                    }
                    if player.failedId == message.id {
                        Text("Couldn't play")
                            .font(.caption2)
                            .foregroundStyle(foreground)
                    }
                    Spacer(minLength: 0)
                    if isCurrent {
                        Button {
                            player.cycleRate()
                        } label: {
                            Text(player.rate.label)
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(background)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(foreground.opacity(0.85), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Playback speed \(player.rate.label)")
                        .accessibilityHint("Changes the speed")
                    }
                }
                // Fixed height: the speed pill appearing must not resize the row
                // (auto-scroll treats a growing row as new content).
                .frame(width: waveformWidth, height: 16)
            }
        }
        .padding(.leading, compact ? 6 : 8)
        .padding(.trailing, compact ? 10 : 12)
        .padding(.vertical, compact ? 5 : 8)
        .background(fill ?? background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onLongPressGesture(perform: onLongPress)
        .onChange(of: isDragging) { _, dragging in
            // A cancelled drag never reaches onEnded; drop the scrub preview.
            if !dragging { scrubFraction = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Voice message, \(MediaDuration.label(seconds: duration))")
    }

    private func playButton(isCurrent: Bool) -> some View {
        let size: CGFloat = compact ? 28 : 34
        return Button {
            player.togglePlay(message)
        } label: {
            ZStack {
                Circle().fill(foreground)
                if isCurrent && player.isLoading {
                    ProgressView()
                        .tint(background)
                        .controlSize(.small)
                } else {
                    Image(systemName: iconName(isCurrent: isCurrent))
                        .font(.system(size: compact ? 12 : 14, weight: .bold))
                        .foregroundStyle(background)
                        .offset(x: isCurrent && player.isPlaying ? 0 : 1)
                }
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCurrent && player.isPlaying ? "Pause" : "Play voice message")
    }

    private func iconName(isCurrent: Bool) -> String {
        if player.failedId == message.id { return "arrow.clockwise" }
        return isCurrent && player.isPlaying ? "pause.fill" : "play.fill"
    }

    /// Horizontal drags scrub; vertical drags are left to the thread's scroll view.
    private func scrubGesture(isCurrent: Bool) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                let isHorizontal = abs(value.translation.width) > abs(value.translation.height)
                guard scrubFraction != nil || isHorizontal else { return }
                scrubFraction = min(max(Double(value.location.x / waveformWidth), 0), 1)
            }
            .onEnded { value in
                let wasScrubbing = scrubFraction != nil
                    || abs(value.translation.width) > abs(value.translation.height)
                scrubFraction = nil
                guard wasScrubbing else { return }
                seek(to: Double(value.location.x / waveformWidth), isCurrent: isCurrent)
            }
    }

    private func seek(to fraction: Double, isCurrent: Bool) {
        let clamped = min(max(fraction, 0), 1)
        if isCurrent {
            player.seek(to: clamped)
        } else {
            player.play(message, from: clamped)
        }
    }
}

/// Voice message still uploading, or failed (inside `PendingMediaBubble`).
struct PendingVoiceContent: View {
    let item: PendingMedia
    var background: Color = .accentFill
    /// See-through pill over a chat background image; nil uses `background`.
    var fill: Color? = nil
    var foreground: Color = .onAccentFill

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(foreground.opacity(item.isFailed ? 1 : 0.85))
                switch item.phase {
                case .failed:
                    Image(systemName: "exclamationmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.red)
                case .uploading(let value):
                    ProgressView(value: value)
                        .progressViewStyle(.circular)
                        .tint(background)
                        .controlSize(.small)
                default:
                    ProgressView()
                        .tint(background)
                        .controlSize(.small)
                }
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 4) {
                VoiceWaveformView(levels: item.waveform ?? [], color: foreground)
                    .frame(width: 150, height: 24)
                Text(MediaDuration.label(seconds: item.durationSeconds ?? 0))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(foreground)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .background(fill ?? background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .opacity(fill != nil ? 1 : (item.isFailed ? 0.6 : 0.8))
        .accessibilityElement()
        .accessibilityLabel(item.isFailed ? "Voice message, not delivered" : "Sending voice message")
    }
}

/// Replaces the text field while recording: timer, live waveform, and Cancel
/// (or "slide to cancel" while holding the mic).
struct VoiceRecordingBar: View {
    let recorder: VoiceRecorder
    /// The finger is down on the mic (hold-to-record mode).
    let isHolding: Bool
    /// Current horizontal drag of the held mic (negative = left).
    let slideOffset: CGFloat
    let slideThreshold: CGFloat
    let onCancel: () -> Void
    let onResume: () -> Void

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
            indicator
            Text(MediaDuration.label(seconds: recorder.elapsed))
                .font(.subheadline.monospacedDigit())
            if case .paused(let reason) = recorder.phase {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Color.smallPrint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if recorder.elapsed < VoiceLimits.maxDuration {
                    Button(action: onResume) {
                        Image(systemName: "mic.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Resume recording")
                }
            } else if isHolding {
                VoiceWaveformView(levels: recorder.liveLevels, progress: 1, color: .red, barWidth: 2, spacing: 1.5)
                    .frame(width: 56, height: 22)
                Spacer(minLength: 4)
                SlideToCancelHint(offset: slideOffset, threshold: slideThreshold)
            } else {
                VoiceWaveformView(levels: recorder.liveLevels, progress: 1, color: .red, barWidth: 2, spacing: 1.5)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 36)
        .background(ThreadGlass.composerFill(on: surface), in: Capsule())
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var indicator: some View {
        if case .paused = recorder.phase {
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Paused")
        } else {
            RecordingDot()
        }
    }
}

/// Blinks while something is being recorded.
struct RecordingDot: View {
    @State private var blink = false

    var body: some View {
        Circle()
            .fill(.red)
            .frame(width: 9, height: 9)
            .opacity(blink ? 0.25 : 1)
            .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: blink)
            .onAppear { blink = true }
            .accessibilityLabel("Recording")
    }
}

/// Follows the finger and fades as a held recording button is slid left (negative `offset`).
struct SlideToCancelHint: View {
    let offset: CGFloat
    let threshold: CGFloat

    var body: some View {
        let progress = min(1, max(0, -offset / threshold))
        return HStack(spacing: 2) {
            Image(systemName: "chevron.left")
            Text("Slide to cancel")
        }
        .font(.footnote)
        .foregroundStyle(Color.smallPrint)
        .offset(x: min(0, offset) * 0.5)
        .opacity(1 - progress * 0.7)
        .lineLimit(1)
    }
}

/// Mic or video button next to Send. Tap mode: a plain button. Hold mode: `HoldToRecordButton`.
struct RecordButton: View {
    let mode: VoiceRecordingMode
    let systemImage: String
    var iconSize: CGFloat = 20
    let label: String
    let isHolding: Bool
    let onTap: () -> Void
    let onHoldBegan: () -> Void
    let onHoldChanged: (CGFloat) -> Void
    let onHoldEnded: () -> Void
    let onHoldInterrupted: () -> Void

    var body: some View {
        switch mode {
        case .tapToggle:
            Button(action: onTap) { RecordButtonIcon(systemImage: systemImage, size: iconSize) }
                .accessibilityLabel(label)
        case .holdToRecord:
            HoldToRecordButton(
                systemImage: systemImage,
                iconSize: iconSize,
                label: label,
                isHolding: isHolding,
                onTap: onTap,
                onHoldBegan: onHoldBegan,
                onHoldChanged: onHoldChanged,
                onHoldEnded: onHoldEnded,
                onHoldInterrupted: onHoldInterrupted
            )
        }
    }
}

/// Composer button to press to start, drag left to cancel, release to send. A hold the system
/// cancels (incoming call, app switch, Control Center…) reports `onHoldInterrupted`.
struct HoldToRecordButton: View {
    let systemImage: String
    let iconSize: CGFloat
    let label: String
    let isHolding: Bool
    /// VoiceOver, which can't hold.
    let onTap: () -> Void
    let onHoldBegan: () -> Void
    let onHoldChanged: (CGFloat) -> Void
    let onHoldEnded: () -> Void
    let onHoldInterrupted: () -> Void

    @GestureState private var pressing = false
    @State private var began = false

    var body: some View {
        // Not while holding: the backing would cover the red circle.
        RecordButtonIcon(systemImage: systemImage, size: iconSize, hasBacking: !isHolding)
            .foregroundStyle(isHolding ? Color.white : Color.accentColor)
            .background {
                Circle()
                    .fill(isHolding ? Color.red : Color.clear)
                    .frame(width: 44, height: 44)
            }
            .scaleEffect(isHolding ? 1.2 : 1)
            .animation(.easeOut(duration: 0.15), value: isHolding)
            .contentShape(Rectangle())
            .gesture(
                // Global space: the composer can move while the finger is down.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($pressing) { _, state, _ in state = true }
                    .onChanged { value in
                        if !began {
                            began = true
                            onHoldBegan()
                        }
                        onHoldChanged(value.translation.width)
                    }
                    .onEnded { _ in
                        began = false
                        onHoldEnded()
                    }
            )
            .onChange(of: pressing) { _, isPressing in
                guard !isPressing else { return }
                // onEnded (a normal release) runs first; if it didn't, the system
                // cancelled the gesture. The thread ignores this after a release.
                DispatchQueue.main.async {
                    began = false
                    onHoldInterrupted()
                }
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityHint("Hold to record, release to send")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTap() }
    }
}

/// Icon of a composer button that records.
struct RecordButtonIcon: View {
    let systemImage: String
    var size: CGFloat = 20
    var hasBacking = true

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size))
            .frame(width: 32, height: 36)
            .modifier(ComposerButtonBacking(isOn: hasBacking))
    }
}
