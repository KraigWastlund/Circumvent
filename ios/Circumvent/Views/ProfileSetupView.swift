import SwiftUI

struct ProfileSetupView: View {
    @Environment(AppSession.self) private var appSession
    @State private var displayName = ""
    @State private var avatarColor = AvatarPalette.colors[0]
    @State private var isSaving = false
    @State private var pendingPhoto: ProcessedImage?
    @State private var pendingPreview: UIImage?
    @State private var photoError: String?

    var body: some View {
        NavigationStack {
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
                    .foregroundStyle(.secondary)
                TextField("Display name", text: $displayName)
                    .textContentType(.name)
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                colorPicker
                if let error = appSession.bannerError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                Button {
                    isSaving = true
                    Task {
                        await appSession.saveProfile(
                            displayName: displayName,
                            avatarColor: avatarColor,
                            pendingPhoto: pendingPhoto?.data
                        )
                        isSaving = false
                    }
                } label: {
                    Text(isSaving ? "Saving…" : "Continue")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
            }
            .padding(24)
            .navigationTitle("Profile")
        }
    }

    private var colorPicker: some View {
        HStack(spacing: 12) {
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
}
