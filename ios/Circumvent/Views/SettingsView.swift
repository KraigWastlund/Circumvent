import KraigMoreApps
import SwiftUI

struct SettingsView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var displayName = ""
    @State private var avatarColor = AvatarPalette.colors[0]
    @State private var isSaving = false
    @State private var crashReportsEnabled = AppDiagnostics.crashReportsEnabled
    @State private var showFeedback = false
    @State private var showMoreApps = false
    /// Device-only voice message settings.
    @AppStorage(VoiceSettings.recordingModeKey) private var voiceRecordingMode: VoiceRecordingMode = .defaultMode
    @AppStorage(VoiceSettings.autoPlayInChatKey) private var voiceAutoPlay = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        AvatarView(
                            name: displayName.isEmpty ? "You" : displayName,
                            colorHex: avatarColor,
                            photoURL: appSession.profile?.photoURL,
                            size: 72
                        )
                        ProfilePhotoMenu(
                            hasPhoto: appSession.profile?.photoURL != nil,
                            isBusy: appSession.isUpdatingPhoto,
                            onPicked: { processed in
                                Task { await appSession.updateProfilePhoto(jpeg: processed.data) }
                            },
                            onRemove: {
                                Task { await appSession.removeProfilePhoto() }
                            },
                            onError: { appSession.bannerError = $0 }
                        )
                    }
                    .frame(maxWidth: .infinity)
                    // The default separator under this row aligns to the centered
                    // "Add photo" label, so it looks short and inset. Hide it.
                    .listRowSeparator(.hidden, edges: .bottom)
                    TextField("Display name", text: $displayName)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(AvatarPalette.colors, id: \.self) { hex in
                                Circle()
                                    .fill(AvatarPalette.color(from: hex))
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        if hex == avatarColor {
                                            Circle().strokeBorder(.primary, lineWidth: 2)
                                        }
                                    }
                                    .onTapGesture { avatarColor = hex }
                            }
                        }
                    }
                    if let phone = appSession.profile?.phoneNumber {
                        LabeledContent("Phone", value: PhoneNumberNormalizer.prettyE164(phone))
                    }
                }

                if let error = appSession.bannerError {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
                }

                Section {
                    Button("Save profile") {
                        isSaving = true
                        Task {
                            await appSession.saveProfile(displayName: displayName, avatarColor: avatarColor)
                            isSaving = false
                        }
                    }
                    .disabled(isSaving)

                    Button("Sign out", role: .destructive) {
                        appSession.signOut()
                        dismiss()
                    }
                }

                Section {
                    Picker("Recording", selection: $voiceRecordingMode) {
                        ForEach(VoiceRecordingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("voiceRecordingMode")
                } header: {
                    Text("Voice Messages")
                } footer: {
                    Text(voiceRecordingMode == .holdToRecord
                         ? "Hold the mic button while you talk and let go to send. Slide left to cancel."
                         : "Tap the mic button to start recording, then tap Send.")
                }

                Section {
                    Toggle(isOn: $voiceAutoPlay) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Play Automatically", systemImage: "play.circle")
                            Text("New voice messages play as they arrive while you're viewing that chat.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("voiceAutoPlay")
                }

                Section {
                    NavigationLink {
                        WhatsNewView()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("What's New", systemImage: "sparkles")
                            Text(verbatim: "Version \(AppVersion.display)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("whatsNew")
                }

                // KraigKit settings, matching Boing, RideSpeed and Lost in Spacey.
                Section {
                    Button {
                        ChatterificShare.share()
                    } label: {
                        Label("Share Yak Yak", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("shareChatterific")

                    if let reviewURL = AppLinks.writeReviewURL {
                        Button {
                            openURL(reviewURL)
                        } label: {
                            Label("Rate Yak Yak", systemImage: "star")
                        }
                        .accessibilityIdentifier("rateChatterific")
                    }

                    Button {
                        showMoreApps = true
                    } label: {
                        HStack {
                            MoreAppsLinkRow(title: "More Apps", subtitle: "Other apps from KTW APPS LLC")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("moreApps")
                } header: {
                    Text("Share")
                }

                Section {
                    Button {
                        openURL(AppLinks.supportMailURL)
                    } label: {
                        Label("Support", systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("support")

                    Button {
                        showFeedback = true
                    } label: {
                        Label("Send Feedback", systemImage: "envelope")
                    }
                    .accessibilityIdentifier("sendFeedback")

                    Link(destination: AppLinks.privacyPolicyURL) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("privacyPolicy")
                } header: {
                    Text("Support")
                }

                Section {
                    Toggle(isOn: $crashReportsEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Crash Reports", systemImage: "exclamationmark.triangle")
                            Text("Send anonymous crash and diagnostic data to help fix bugs.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: crashReportsEnabled) { _, enabled in
                        AppDiagnostics.setCrashReportsEnabled(enabled)
                    }
                    .accessibilityIdentifier("crashReports")
                } header: {
                    Text("Diagnostics")
                } footer: {
                    Text(verbatim: versionFooter)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 8)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showFeedback) {
                ChatterificFeedbackSheet()
            }
            .sheet(isPresented: $showMoreApps) {
                ChatterificMoreAppsSheet()
            }
        }
        // On the stack, not the form, so coming back from What's New keeps unsaved profile edits.
        .onAppear {
            displayName = appSession.profile?.displayName ?? ""
            avatarColor = appSession.profile?.avatarColor ?? AvatarPalette.colors[0]
            crashReportsEnabled = AppDiagnostics.crashReportsEnabled
        }
    }

    private var versionFooter: String {
        "Yak Yak \(AppVersion.display)"
    }
}
