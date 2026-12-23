import SwiftUI
import UniformTypeIdentifiers

/// Opens the sound picker, showing the current choice, or the paywall without Yak Yak Plus.
/// For Settings, Chat info and a person's profile.
struct AlertSoundLink: View {
    let target: AlertSoundTarget
    var title = "Alert Sound"
    var systemImage = "bell"
    @State private var showPaywall = false

    var body: some View {
        Group {
            if PlusStore.shared.hasPlus {
                NavigationLink {
                    AlertSoundPickerView(target: target, title: title)
                } label: {
                    LabeledContent {
                        Text(AlertSoundLibrary.shared.summary(for: target))
                    } label: {
                        Label(title, systemImage: systemImage)
                    }
                }
            } else {
                Button { showPaywall = true } label: {
                    LabeledContent {
                        PlusLock()
                    } label: {
                        Label(title, systemImage: systemImage)
                    }
                }
                .foregroundStyle(.primary)
            }
        }
        .accessibilityIdentifier("alertSound")
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}

/// Chooses the sound of new messages, for one chat, one person or everything else. Tapping a
/// sound chooses and plays it.
struct AlertSoundPickerView: View {
    let target: AlertSoundTarget
    var title = "Alert Sound"

    private let library = AlertSoundLibrary.shared
    @State private var preview = AlertSoundPreview()
    /// The sound being downloaded to play it.
    @State private var loading: String?
    @State private var previewTask: Task<Void, Never>?
    @State private var newSound: NewSound?
    @State private var showFiles = false
    @State private var isReadingFile = false
    @State private var fileError: String?
    @State private var renaming: AlertSound?
    @State private var newName = ""
    @State private var deleting: AlertSound?

    var body: some View {
        List {
            Section {
                if target != .allChats {
                    choiceRow(nil, name: fallbackName)
                }
                choiceRow(AlertSound.system, name: "iPhone Default")
            } footer: {
                if let error = library.saveError {
                    Text(error).foregroundStyle(.red)
                }
            }

            if library.hasLoadError || !library.isLoaded || !library.catalog.isEmpty {
                Section {
                    if library.hasLoadError {
                        Text("Couldn't load all sounds.")
                            .foregroundStyle(.red)
                        Button("Try Again") { library.retryIfNeeded() }
                    } else if !library.isLoaded {
                        ProgressView()
                    }
                    ForEach(library.catalog) { sound in
                        choiceRow(sound.fileName, name: sound.name, sound: sound)
                    }
                } header: {
                    Text("Yak Yak Sounds")
                }
            }

            Section {
                ForEach(library.settings.customSounds) { sound in
                    HStack {
                        choiceRow(sound.fileName, name: sound.name, sound: sound)
                        editMenu(for: sound)
                    }
                }
                Button {
                    stopPreview()
                    newSound = .recording
                } label: {
                    Label("Record a Sound", systemImage: "mic")
                }
                Button {
                    stopPreview()
                    showFiles = true
                } label: {
                    HStack {
                        Label("Choose an Audio File", systemImage: "folder")
                        if isReadingFile {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isReadingFile)
            } header: {
                Text("My Sounds")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let fileError {
                        Text(fileError).foregroundStyle(.red)
                    }
                    Text("Only you can hear and use the sounds you add.")
                        .foregroundStyle(Color.smallPrint)
                }
            }
        }
        .appScreenBackground(grouped: true)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.audio]) { result in
            read(result)
        }
        .sheet(item: $newSound) { NewAlertSoundView(source: $0, target: target) }
        .alert(
            "Rename Sound",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
            presenting: renaming
        ) { sound in
            TextField("Name", text: $newName)
            Button("Save") { library.rename(sound, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { sound in
            Button("Delete", role: .destructive) {
                stopPreview()
                library.delete(sound)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Chats and people that use it go back to their usual sound.")
        }
        .onAppear { library.retryIfNeeded() }
        .onDisappear(perform: stopPreview)
    }

    /// The iPhone's own sound counts as chosen in Settings when nothing else is.
    private var selection: String? {
        let choice = library.settings.usableChoice(for: target)
        return target == .allChats ? choice ?? AlertSound.system : choice
    }

    private var fallbackName: String {
        let fallback = library.fallback(for: target)
        return fallback.sound.map { "\(fallback.name) (\($0))" } ?? fallback.name
    }

    /// iOS has no way to play its own notification sound, so rows without a `sound` are silent.
    private func choiceRow(_ choice: String?, name: String, sound: AlertSound? = nil) -> some View {
        Button {
            library.choose(choice, for: target)
            if let sound { play(sound) } else { stopPreview() }
        } label: {
            HStack {
                Text(name)
                Spacer()
                if let sound {
                    if loading == sound.fileName {
                        ProgressView()
                    } else if preview.playingURL?.lastPathComponent == sound.fileName {
                        Image(systemName: "speaker.wave.2")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                if selection == choice {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        // Borderless: with a plain or default style, the "…" next to it couldn't be tapped.
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .accessibilityAddTraits(selection == choice ? .isSelected : [])
    }

    private func editMenu(for sound: AlertSound) -> some View {
        Menu {
            Button {
                newName = sound.name
                renaming = sound
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deleting = sound
            } label: {
                Label("Delete", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(minWidth: 44, minHeight: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Options for \(sound.name)")
    }

    private func play(_ sound: AlertSound) {
        stopPreview()
        loading = sound.fileName
        previewTask = Task {
            let url = try? await library.file(for: sound)
            guard !Task.isCancelled else { return }
            loading = nil
            if let url { preview.play(url) }
        }
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        loading = nil
        preview.stop()
    }

    private func read(_ result: Result<URL, Error>) {
        fileError = nil
        guard case .success(let url) = result else {
            fileError = "Couldn't open that file."
            return
        }
        isReadingFile = true
        Task {
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    let isScoped = url.startAccessingSecurityScopedResource()
                    defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                    return try AlertSoundConverter.convert(url)
                }.value
                newSound = .file(file, name: url.deletingPathExtension().lastPathComponent)
            } catch {
                fileError = error.localizedDescription
            }
            isReadingFile = false
        }
    }
}

/// Where a new sound comes from.
enum NewSound: Identifiable {
    case recording
    case file(AlertSoundConverter.Output, name: String)

    var id: String {
        switch self {
        case .recording: return "recording"
        case .file(let file, _): return file.fileURL.path
        }
    }
}

/// Records a sound, or takes a converted file, then lets the person hear, name and save it.
private struct NewAlertSoundView: View {
    let source: NewSound
    let target: AlertSoundTarget

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var recorder = VoiceRecorder()
    @State private var preview = AlertSoundPreview()
    @State private var sound: AlertSoundConverter.Output?
    @State private var name = ""
    @State private var isPreparing = false
    @State private var isSaving = false
    @State private var isClosed = false
    @State private var errorMessage: String?
    @State private var showMicDenied = false

    /// Long enough to skip an accidental double tap.
    private static let minRecording: TimeInterval = 0.3

    var body: some View {
        NavigationStack {
            Form {
                if let sound {
                    Section {
                        Button {
                            preview.isPlaying ? preview.stop() : preview.play(sound.fileURL)
                        } label: {
                            Label(
                                preview.isPlaying ? "Stop" : "Play",
                                systemImage: preview.isPlaying ? "stop.fill" : "play.fill"
                            )
                        }
                        TextField("Name", text: $name)
                        if case .recording = source {
                            Button("Record Again") {
                                discard()
                                record()
                            }
                        }
                    } footer: {
                        if sound.isTrimmed {
                            Text("Alert sounds can't be longer than 30 seconds, so only the beginning is used.")
                                .foregroundStyle(Color.smallPrint)
                        }
                    }
                    .disabled(isSaving)
                } else {
                    Section {
                        recordButton
                    } footer: {
                        Text("Up to 30 seconds.")
                            .foregroundStyle(Color.smallPrint)
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .appScreenBackground(grouped: true)
            .navigationTitle("New Sound")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save", action: save)
                            .disabled(sound == nil || AlertSound.cleanName(name) == nil)
                    }
                }
            }
            .alert("Microphone Access Needed", isPresented: $showMicDenied) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("To record a sound, allow Yak Yak to use the microphone in Settings.")
            }
        }
        .interactiveDismissDisabled(isSaving || recorder.isActive)
        .onAppear {
            guard sound == nil, case .file(let file, let fileName) = source else { return }
            sound = file
            name = AlertSound.cleanName(fileName) ?? ""
        }
        .onChange(of: recorder.elapsed) { _, elapsed in
            if elapsed >= AlertSound.maxDuration { finishRecording() }
        }
        .onChange(of: recorder.phase) { _, phase in
            // Interrupted, such as by a call: keep what was recorded.
            if case .paused = phase { finishRecording() }
        }
        .onDisappear {
            isClosed = true
            recorder.cancel()
            // Still being uploaded: `save` removes it.
            if !isSaving { discard() }
        }
    }

    private var recordButton: some View {
        Button {
            recorder.isActive ? finishRecording() : record()
        } label: {
            VStack(spacing: 8) {
                if isPreparing {
                    ProgressView()
                        .frame(height: 56)
                } else {
                    Image(systemName: recorder.isActive ? "stop.circle.fill" : "record.circle")
                        .font(.system(size: 56))
                        .foregroundStyle(.red)
                }
                Text(recorder.isActive
                     ? "Stop  \(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))"
                     : "Record")
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .disabled(isPreparing)
    }

    private func record() {
        errorMessage = nil
        switch MicrophonePermission.current {
        case .granted:
            startRecorder()
        case .denied:
            showMicDenied = true
        case .undetermined:
            Task {
                guard await MicrophonePermission.request() else {
                    showMicDenied = true
                    return
                }
                if !isClosed { startRecorder() }
            }
        }
    }

    private func startRecorder() {
        preview.stop()
        do {
            try recorder.start()
        } catch {
            errorMessage = "Couldn't start recording."
        }
    }

    private func finishRecording() {
        guard recorder.isActive else { return }
        guard let recording = recorder.finish(minDuration: Self.minRecording) else {
            errorMessage = "That was too short. Try again."
            return
        }
        isPreparing = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                defer { try? FileManager.default.removeItem(at: recording.fileURL) }
                return Result { try AlertSoundConverter.convert(recording.fileURL) }
            }.value
            isPreparing = false
            switch result {
            case .success(let converted):
                sound = converted
                if isClosed { discard() }
            case .failure:
                errorMessage = "Couldn't use that recording. Try again."
            }
        }
    }

    private func discard() {
        preview.stop()
        if let sound { try? FileManager.default.removeItem(at: sound.fileURL) }
        sound = nil
    }

    private func save() {
        guard let sound, let name = AlertSound.cleanName(name) else { return }
        preview.stop()
        errorMessage = nil
        isSaving = true
        Task {
            do {
                try await AlertSoundLibrary.shared.add(sound.fileURL, name: name, for: target)
                isSaving = false
                discard()
                dismiss()
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
                if isClosed { discard() }
            }
        }
    }
}
