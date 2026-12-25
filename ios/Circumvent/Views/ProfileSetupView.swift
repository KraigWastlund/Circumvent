import SwiftUI

struct ProfileSetupView: View {
    @Environment(AppSession.self) private var appSession
    @State private var displayName = ""
    @State private var avatarColor = AvatarPalette.colors[0]
    @State private var bubbleTextColor: String?
    @State private var isSaving = false
    @State private var pendingPhoto: ProcessedImage?
    @State private var pendingPreview: UIImage?
    @State private var photoError: String?

    var body: some View {
        NavigationStack {
            // The color pickers and preview don't fit above the keyboard or on a small phone.
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        AvatarView(
                            name: displayName.isEmpty ? "You" : displayName,
                            colorHex: avatarColor,
                            localImage: pendingPreview,
                            size: 84
                        )
                        ProfilePhotoMenu(
                            hasPhoto: pendingPhoto != nil,
                            isBusy: isSaving,
                            onPicked: { processed in
                                photoError = nil
                                pendingPhoto = processed
                                pendingPreview = UIImage(data: processed.data)
                            },
                            onRemove: {
                                pendingPhoto = nil
                                pendingPreview = nil
                            },
                            onError: { photoError = $0 }
                        )
                        if let photoError {
                            Text(photoError).font(.footnote).foregroundStyle(.red)
                        }
                    }
                    Text("Set up your profile")
                        .font(.title2.bold())
                    Text("Your family will see this name in chats.")
                        .foregroundStyle(Color.smallPrint)
                    TextField("Display name", text: $displayName)
                        .textContentType(.name)
                        .padding(12)
                        .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 12))
                    ProfileColorPicker(hex: $avatarColor)
                    ProfileFontColorPicker(hex: $bubbleTextColor, bubbleHex: avatarColor)
                    if let error = appSession.bannerError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    Button {
                        isSaving = true
                        Task {
                            await appSession.saveProfile(
                                displayName: displayName,
                                avatarColor: avatarColor,
                                bubbleTextColor: bubbleTextColor,
                                pendingPhoto: pendingPhoto?.data
                            )
                            isSaving = false
                        }
                    } label: {
                        Text(isSaving ? "Saving…" : "Continue")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.accentProminent)
                    .disabled(isSaving || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .appScreenBackground()
            .navigationTitle("Profile")
        }
    }
}
