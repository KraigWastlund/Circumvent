import SwiftUI

/// Group info "Invite someone" section: find people on Yak Yak by name and
/// invite them. Both steps run in Cloud Functions, so no phone number is shown or sent to
/// this device.
struct MemberNameSearchSection: View {
    let chatId: String
    let memberIds: [String]
    /// People with an open invite. They count toward the size limit.
    let invitedIds: [String]

    @State private var query = ""
    @State private var results: [DirectoryPerson] = []
    @State private var isSearching = false
    @State private var invitingUid: String?
    @State private var statusText: String?
    @State private var errorText: String?

    private let directory = MemberDirectoryRepository()
    private static let maxMembers = 16

    private var isFull: Bool { memberIds.count + invitedIds.count >= Self.maxMembers }

    var body: some View {
        Section {
            TextField("Search by name", text: $query)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .task(id: query) { await search(query) }

            if isSearching && results.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Searching…").foregroundStyle(Color.smallPrint)
                }
            }

            ForEach(results) { person in
                row(for: person)
            }

            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
            } else if let statusText {
                Text(statusText)
                    .font(.footnote)
                    .foregroundStyle(Color.smallPrint)
            }
        } header: {
            Text("Invite someone")
        } footer: {
            Group {
                if isFull {
                    Text("This group is full (\(Self.maxMembers) people, counting open invites).")
                } else {
                    Text("Type at least \(MemberSearchLogic.minimumQueryLength) letters of a name. People join when they accept your invite.")
                }
            }
            .foregroundStyle(Color.smallPrint)
        }
    }

    private func row(for person: DirectoryPerson) -> some View {
        HStack(spacing: 12) {
            AvatarView(
                name: person.displayName,
                colorHex: person.avatarColor,
                photoURL: person.photoURL,
                size: 32
            )
            Text(person.displayName)
                .lineLimit(1)
            Spacer(minLength: 8)
            if memberIds.contains(person.uid) {
                Label("Member", systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline)
                    .foregroundStyle(Color.smallPrint)
            } else if invitedIds.contains(person.uid) {
                Text("Invited")
                    .font(.subheadline)
                    .foregroundStyle(Color.smallPrint)
            } else if invitingUid == person.uid {
                ProgressView()
            } else {
                Button("Invite") { invite(person) }
                    .buttonStyle(.bordered)
                    .disabled(invitingUid != nil || isFull)
                    .accessibilityLabel("Invite \(person.displayName)")
            }
        }
    }

    /// Runs for every keystroke; `.task(id:)` cancels the previous run, so the
    /// sleep is the debounce and only the last query reaches the server.
    private func search(_ raw: String) async {
        guard let searchable = MemberSearchLogic.searchableQuery(raw) else {
            results = []
            isSearching = false
            statusText = nil
            errorText = nil
            return
        }
        do {
            try await Task.sleep(for: MemberSearchLogic.debounce)
        } catch {
            return
        }
        isSearching = true
        errorText = nil
        do {
            let found = try await directory.searchByName(searchable)
            guard !Task.isCancelled else { return }
            results = found
            statusText = found.isEmpty ? MemberSearchLogic.noResultsMessage(for: searchable) : nil
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            statusText = nil
            errorText = error.localizedDescription
        }
        isSearching = false
    }

    private func invite(_ person: DirectoryPerson) {
        guard invitingUid == nil else { return }
        invitingUid = person.uid
        errorText = nil
        Task {
            do {
                try await directory.invite(chatId: chatId, uid: person.uid)
                statusText = "Invited \(person.displayName)."
            } catch let error as MemberDirectoryError where error.failure == .alreadyMember {
                statusText = error.localizedDescription
            } catch {
                errorText = error.localizedDescription
            }
            invitingUid = nil
        }
    }
}
