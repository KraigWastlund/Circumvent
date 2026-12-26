import KraigMoreApps
import SwiftUI

struct SettingsView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var displayName = ""
    /// The optional Display Name for every chat.
    @State private var chatDisplayName = ""
    @State private var avatarColor = AvatarPalette.colors[0]
    @State private var bubbleTextColor: String?
    @State private var hasLoadedProfile = false
    /// Done was tapped with a name that can't be saved.
    @State private var showNameError = false
    @State private var confirmSignOut = false
    @State private var isSigningOut = false
    @State private var confirmsDeletion = false
    @State private var isDeletingAccount = false
    @State private var crashReportsEnabled = AppDiagnostics.crashReportsEnabled
    @State private var showFeedback = false
    @State private var showMoreApps = false
    @State private var showPaywall = false
    /// Device-only voice message setting.
    @LiveModeStorage private var liveMode
    @LabsStorage private var recordLayout: ComposerRecordLayout
    /// Device-only light or dark setting. Applied in `CircumventApp`.
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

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
                    TextField("Name", text: $displayName)
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Display Name (optional)", text: $chatDisplayName)
                            .onChange(of: chatDisplayName) { _, new in
                                let limited = ChatDisplayName.limited(new)
                                if limited != new { chatDisplayName = limited }
                            }
                            .accessibilityIdentifier("chatDisplayName")
                        Text("People see your Display Name in chats. Leave it blank to use your regular name. To change it for one chat, open the chat's info.")
                            .font(.footnote)
                            .foregroundStyle(Color.smallPrint)
                    }
                    ProfileColorPicker(hex: $avatarColor)
                    ProfileFontColorPicker(hex: $bubbleTextColor, bubbleHex: avatarColor)
                    if let phone = appSession.profile?.phoneNumber {
                        LabeledContent("Phone", value: PhoneNumberNormalizer.prettyE164(phone))
                    }
                    NavigationLink {
                        ProfileEventsView()
                    } label: {
                        Label("My Birthday & Events", systemImage: "gift")
                    }
                    .accessibilityIdentifier("profileEvents")
                }

                if let error = nameError ?? appSession.bannerError {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
                }

                Section {
                    Button("Sign out", role: .destructive) {
                        confirmSignOut = true
                    }
                    .confirmationDialog(
                        "Sign out of Yak Yak?",
                        isPresented: $confirmSignOut,
                        titleVisibility: .visible
                    ) {
                        Button("Sign out", role: .destructive) {
                            isSigningOut = true
                            appSession.signOut()
                            dismiss()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("You can sign back in with your phone number.")
                    }
                }

                Section {
                    Button("Delete Account", role: .destructive) { confirmsDeletion = true }
                        .accessibilityIdentifier("deleteAccount")
                }

                Section {
                    Picker(selection: $appearance) {
                        ForEach(AppAppearance.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    } label: {
                        Label("Appearance", systemImage: "circle.lefthalf.filled")
                    }
                    .accessibilityIdentifier("appearance")
                    PinnedColumnsPicker()
                }

                Section {
                    AlertSoundLink(target: .allChats)
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Plays for new messages. To give a chat its own sound, open the chat's info.")
                        .foregroundStyle(Color.smallPrint)
                }

                Section {
                    Toggle(isOn: $liveMode) {
                        Label("Live Mode", systemImage: "waveform")
                    }
                    .tint(.accentFill)
                    .accessibilityIdentifier("voiceLiveMode")
                } header: {
                    Text("Voice Messages")
                } footer: {
                    Text(liveMode
                         ? "\(recordHint) and let go to send. Slide left to cancel. New voice messages play as they arrive while you're viewing that chat."
                         : "\(recordHint), then tap Send. Turn on Live Mode to hold to record and play new voice messages automatically while you're viewing that chat.")
                        .foregroundStyle(Color.smallPrint)
                }

                Section {
                    NavigationLink {
                        BlockedPeopleView()
                    } label: {
                        Label("Blocked People", systemImage: "hand.raised.slash")
                    }
                    .accessibilityIdentifier("blockedPeople")
                }

                Section {
                    NavigationLink {
                        WhatsNewView()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("What's New", systemImage: "sparkles")
                            Text(verbatim: "Version \(AppVersion.display)")
                                .font(.footnote)
                                .foregroundStyle(Color.smallPrint)
                        }
                    }
                    .accessibilityIdentifier("whatsNew")
                }

                StoreSettingsSections(showPaywall: $showPaywall)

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

                    Link(destination: AppLinks.termsOfUseURL) {
                        Label("Terms of Use", systemImage: "doc.text")
                    }
                    .accessibilityIdentifier("termsOfUse")
                } header: {
                    Text("Support")
                }

                SimulateFreeSection()

                LabsSection()

                Section {
                    Toggle(isOn: $crashReportsEnabled) {
                        SettingsToggleLabel(
                            title: "Crash Reports",
                            subtitle: "Send anonymous crash and diagnostic data to help fix bugs.",
                            systemImage: "exclamationmark.triangle"
                        )
                    }
                    .onChange(of: crashReportsEnabled) { _, enabled in
                        AppDiagnostics.setCrashReportsEnabled(enabled)
                    }
                    .tint(.accentFill)
                    .accessibilityIdentifier("crashReports")
                } header: {
                    Text("Diagnostics")
                } footer: {
                    LabsVersionFooter()
                }
            }
            .appScreenBackground(grouped: true)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { done() }
                }
            }
            .alert("Delete your account?", isPresented: $confirmsDeletion) {
                Button("Delete Account", role: .destructive) { deleteAccount() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AccountDeletion.warning)
            }
            .sheet(isPresented: $showFeedback) {
                ChatterificFeedbackSheet()
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .modifier(StoreNoticeAlert(isFrontmost: !showPaywall))
            .sheet(isPresented: $showMoreApps) {
                ChatterificMoreAppsSheet()
            }
        }
        .task { await PlusStore.shared.loadProducts() }
        // On the stack, not the form, so coming back from What's New keeps unsaved profile edits.
        .onAppear {
            crashReportsEnabled = AppDiagnostics.crashReportsEnabled
            // Once, so coming back from the camera or photo crop keeps them too.
            guard !hasLoadedProfile, let profile = appSession.profile else { return }
            hasLoadedProfile = true
            displayName = profile.displayName
            chatDisplayName = profile.chatDisplayName ?? ""
            avatarColor = profile.avatarColor
            bubbleTextColor = profile.bubbleTextColor
        }
        // Done and swiping down both save, so a picked color is never silently dropped.
        .onDisappear(perform: saveAfterClose)
    }

    /// How a recording starts.
    private var recordHint: String {
        switch (recordLayout, liveMode) {
        case (.fiveButtons, true): return "Hold the mic or video button to record"
        case (.fiveButtons, false): return "Tap the mic or video button to start recording"
        case (.fourButtons, true): return "Hold the record button, slide up to the mic or camera to record,"
        case (.fourButtons, false): return "Tap the record button, then the mic or camera to start recording"
        }
    }

    private var edit: ProfileEdit {
        ProfileEdit(
            displayName: displayName, chatDisplayName: chatDisplayName,
            avatarColor: avatarColor, bubbleTextColor: bubbleTextColor
        )
    }

    /// Goes away as soon as the name is fixed.
    private var nameError: String? {
        guard showNameError, !edit.hasValidName else { return nil }
        return UserRepositoryError.invalidDisplayName.localizedDescription
    }

    /// Closing saves the profile. Stays open if the name can't be saved.
    private func done() {
        guard !hasLoadedProfile || edit.hasValidName else {
            showNameError = true
            return
        }
        dismiss()
    }

    private func deleteAccount() {
        isDeletingAccount = true
        dismiss()
        let session = appSession
        Task { await session.deleteAccount() }
    }

    private func saveAfterClose() {
        guard hasLoadedProfile, !isSigningOut, !isDeletingAccount,
              let saved = appSession.profile,
              let unsaved = edit.unsaved(comparedTo: saved) else { return }
        let session = appSession
        Task { await session.saveProfileAfterClose(unsaved) }
    }
}

/// A toggle's icon, title and explanation. The label has to be the outermost view: inside a
/// stack, a form toggle puts the icon above the title instead of beside it.
private struct SettingsToggleLabel: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(Color.smallPrint)
            }
        } icon: {
            Image(systemName: systemImage)
        }
    }
}
