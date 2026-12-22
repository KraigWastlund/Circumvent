import SwiftUI

struct SettingsView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    @State private var displayName = ""
    @State private var avatarColor = AvatarPalette.colors[0]
    @State private var isSaving = false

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
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                displayName = appSession.profile?.displayName ?? ""
                avatarColor = appSession.profile?.avatarColor ?? AvatarPalette.colors[0]
            }
        }
    }
}
