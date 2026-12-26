import SwiftUI
import FirebaseFirestore
import PhotosUI

struct ChatInfoView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    @State var chat: Chat
    /// The chat's shared style, kept live by the thread's chat listener (unlike `chat`,
    /// which is a copy from when this screen opened).
    let sharedThreadStyle: ThreadStyle?
    /// True from confirming Leave until it fails. Stays true once the user has left.
    @Binding var isLeaving: Bool
    /// Called right before leaving, while the user still has access to the chat.
    var onLeaving: () -> Void = {}
    /// The user left the group; whoever presented this screen closes it and the chat.
    var onLeft: () -> Void
    /// Saving the group name or background failed when this screen was already swiped away,
    /// so the error has to be shown by whoever presented it.
    var onSaveFailedAfterClose: (String) -> Void = { _ in }
    @State private var title: String = ""
    @State private var hasLoadedTitle = false
    @State private var phoneInput = ""
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var confirmLeave = false
    @State private var isSavingName = false
    @State private var nameError: String?
    @State private var nameSave = NameSaveState()
    /// Style this device saved before styles were shared; shown until a shared one is set.
    @State private var localThreadStyle: ThreadStyle?
    @State private var chatListener: ListenerRegistration?
    @State private var invites: [GroupInvite] = []
    @State private var invitesListener: ListenerRegistration?
    @State private var inviteStatus: String?
    @State private var contactInvites = ContactInvites()
    @State private var isInvitingContacts = false
    /// Picked contact who isn't on Yak Yak, on the Messages screen.
    @State private var messagedInvitee: Invitee?
    @State private var showBackgroundLibrary = false
    @State private var showPaywall = false
    /// Code of the group's join link; nil while it is off.
    @State private var joinCode: String?
    @State private var joinLinkListener: ListenerRegistration?
    /// People who asked to join with the link.
    @State private var joinRequests: [String] = []
    @State private var joinRequestsListener: ListenerRegistration?
    @State private var backgroundItem: PhotosPickerItem?
    /// The picked photo, on the positioning screen.
    @State private var pickedBackground: PickedBackground?
    @State private var isSavingBackground = false
    @State private var backgroundError: String?
    /// Member waiting for the "Remove from the group?" or "Block?" confirmation.
    @State private var removeTarget: MemberTarget?
    @State private var blockTarget: MemberTarget?
    @State private var reportTarget: ReportTarget?
    /// Member being removed, blocked or unblocked.
    @State private var workingMemberUid: String?
    @State private var memberError: String?
    /// Member whose profile is open.
    @State private var openedMember: String?

    private let users = UserRepository()
    private let chats = ChatRepository()
    private let directory = MemberDirectoryRepository()

    var body: some View {
        NavigationStack {
            List {
                if chat.isGroup {
                    Section {
                        TextField("Group name (optional)", text: $title)
                            .disabled(isSavingName)
                    } header: {
                        Text("Group name")
                    } footer: {
                        if let nameError {
                            Text(nameError).foregroundStyle(.red)
                        }
                    }
                }

                if !openJoinRequests.isEmpty {
                    Section("Asked to join") {
                        ForEach(openJoinRequests, id: \.self) { uid in
                            JoinRequestRow(
                                chatId: chat.id,
                                uid: uid,
                                name: appSession.name(for: uid, in: chat) ?? "this person"
                            ) {
                                personRow(uid)
                            }
                        }
                    }
                }

                Section {
                    NavigationLink {
                        ChatAlbumView(chatId: chat.id)
                    } label: {
                        Label("Photos & Videos", systemImage: "photo.on.rectangle.angled")
                    }
                    NavigationLink {
                        SharedListsView(chatId: chat.id)
                    } label: {
                        Label("Lists", systemImage: "checklist")
                    }
                    NavigationLink {
                        EventsView(chatId: chat.id)
                    } label: {
                        Label("Birthdays & Events", systemImage: "gift")
                    }
                }

                ChatDisplayNameSection(chat: chat)

                Section {
                    Toggle("Mute notifications", isOn: Binding(
                        get: { chat.isMuted(by: appSession.auth.userId ?? "") },
                        set: { muted in
                            guard let uid = appSession.auth.userId else { return }
                            chat.mutedBy[uid] = muted
                            Task {
                                do {
                                    try await chats.setMuted(chatId: chat.id, uid: uid, muted: muted)
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        }
                    ))
                    .tint(.accentFill)
                    AlertSoundLink(target: .chat(chat.id))
                } footer: {
                    if chat.isGroup { Text("You'll still be notified when someone mentions you by name.") }
                }

                ThreadStylePickerSection(selection: Binding(
                    get: { ThreadStyle.resolved(shared: sharedThreadStyle, local: localThreadStyle) },
                    set: { setThreadStyle($0) }
                ), isLocked: !PlusStore.shared.hasPlus, onLocked: { showPaywall = true })

                ChatBackgroundSection(
                    chatId: chat.id,
                    backgroundPath: chat.backgroundPath,
                    backgroundArea: chat.backgroundArea,
                    isSaving: isSavingBackground,
                    errorMessage: backgroundError,
                    isLocked: !PlusStore.shared.hasPlus,
                    onChoose: {
                        if PlusStore.shared.hasPlus { showBackgroundLibrary = true } else { showPaywall = true }
                    },
                    onRemove: { saveBackground { try await chats.removeBackground(chatId: chat.id) } }
                )

                Section {
                    ForEach(chat.memberIds, id: \.self) { uid in
                        HStack {
                            if uid == appSession.auth.userId {
                                personRow(uid)
                            } else {
                                // Borderless, so the "…" next to it can still be tapped.
                                Button { openedMember = uid } label: {
                                    personRow(uid)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.primary)
                                .accessibilityHint("Opens their profile")
                                memberMenu(for: uid)
                            }
                        }
                    }
                } header: {
                    Text("Members")
                } footer: {
                    if let memberError {
                        Text(memberError).foregroundStyle(.red)
                    }
                }

                if !openInvites.isEmpty {
                    Section {
                        ForEach(openInvites) { invite in
                            personRow(invite.uid)
                        }
                    } header: {
                        Text("Invited")
                    } footer: {
                        Text("They can't see this chat until they accept.")
                            .foregroundStyle(Color.smallPrint)
                    }
                }

                if chat.isGroup {
                    JoinLinkSection(chatId: chat.id, groupTitle: chat.title, code: joinCode)
                    ContactInviteSection(
                        contacts: $contactInvites,
                        isWorking: isInvitingContacts,
                        isFull: chat.memberIds.count + openInvites.count >= NewChatPeople.maxMembers,
                        onPick: inviteContacts,
                        onMessage: { messagedInvitee = $0 }
                    )
                    MemberNameSearchSection(
                        chatId: chat.id,
                        memberIds: chat.memberIds,
                        invitedIds: openInvites.map(\.uid)
                    )
                    Section {
                        TextField("Phone number", text: $phoneInput)
                            .keyboardType(.phonePad)
                        Button("Invite by phone number") { inviteByPhone() }
                            .disabled(isWorking)
                    } header: {
                        Text("Invite by phone number")
                    } footer: {
                        if let inviteStatus {
                            Text(inviteStatus)
                                .foregroundStyle(Color.smallPrint)
                        }
                    }
                    Section {
                        Button(role: .destructive) {
                            confirmLeave = true
                        } label: {
                            HStack {
                                Text("Leave group")
                                if isLeaving {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isLeaving || isWorking)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .appScreenBackground(grouped: true)
            .navigationTitle(chat.isGroup ? "Group info" : "Chat info")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if isSavingName {
                        ProgressView()
                    } else {
                        Button("Done") { done() }
                            .disabled(isLeaving)
                    }
                }
            }
            .alert("Leave this group?", isPresented: $confirmLeave) {
                Button("Leave", role: .destructive) { leave() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You won't see this chat or get its messages unless someone invites you back.")
            }
            .confirmationDialog(
                "Remove \(removeTarget?.name ?? "this person") from the group?",
                isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
                titleVisibility: .visible,
                presenting: removeTarget
            ) { member in
                Button("Remove", role: .destructive) {
                    changeMember(member.uid) { try await chats.removeMember(chatId: chat.id, uid: member.uid) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("They will no longer see this chat or its messages.")
            }
            .blockConfirmation($blockTarget) { uid in
                changeMember(uid) { try await appSession.setBlocked(true, uid: uid) }
            }
            .navigationDestination(item: $openedMember) { PersonProfileView(uid: $0, chatId: chat.id) }
            .sheet(item: $reportTarget) { ReportView(target: $0) }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .sheet(item: $messagedInvitee) { invitee in
                InviteMessageComposer(invitee: invitee) { sent in
                    if sent { contactInvites.messaged.insert(invitee.id) }
                    messagedInvitee = nil
                }
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: $showBackgroundLibrary, selection: $backgroundItem, matching: .images)
            .onChange(of: backgroundItem) { _, item in
                guard let item else { return }
                backgroundItem = nil
                prepareBackground(item)
            }
            .fullScreenCover(item: $pickedBackground) { picked in
                BackgroundPositionView(
                    image: picked.image,
                    sample: backgroundSample,
                    onCancel: { pickedBackground = nil },
                    onConfirm: { area in
                        pickedBackground = nil
                        let chatId = chat.id
                        saveBackground {
                            try await chats.setBackground(chatId: chatId, jpeg: picked.jpeg, area: area)
                        }
                    }
                )
            }
            .onAppear {
                // Also runs when coming back from the album or lists; keep a name being typed.
                if !hasLoadedTitle {
                    title = chat.title ?? ""
                    hasLoadedTitle = true
                }
                localThreadStyle = ThreadStyleStore.load(chatId: chat.id, uid: appSession.auth.userId)
                Task { await appSession.prefetchProfiles(for: [chat]) }
                startListening()
            }
            .onDisappear {
                chatListener?.remove()
                chatListener = nil
                invitesListener?.remove()
                invitesListener = nil
                joinLinkListener?.remove()
                joinLinkListener = nil
                joinRequestsListener?.remove()
                joinRequestsListener = nil
            }
        }
        .interactiveDismissDisabled(isLeaving)
        // On the whole sheet, so it runs when the sheet closes (swipe down included).
        .onDisappear(perform: saveNameAfterClose)
    }

    private func memberMenu(for uid: String) -> some View {
        let name = appSession.name(for: uid, in: chat) ?? "this person"
        return Menu {
            Button {
                reportTarget = ReportTarget(chatId: chat.id, uid: uid, name: name)
            } label: {
                Label("Report", systemImage: "exclamationmark.bubble")
            }
            if appSession.blockedUids.contains(uid) {
                Button {
                    changeMember(uid) { try await appSession.setBlocked(false, uid: uid) }
                } label: {
                    Label("Unblock", systemImage: "hand.raised.slash")
                }
            } else {
                Button(role: .destructive) {
                    blockTarget = MemberTarget(uid: uid, name: name)
                } label: {
                    Label("Block", systemImage: "hand.raised")
                }
            }
            if GroupMembership.canRemove(uid, from: chat, currentUid: appSession.auth.userId) {
                Button(role: .destructive) {
                    removeTarget = MemberTarget(uid: uid, name: name)
                } label: {
                    Label("Remove from Group", systemImage: "person.badge.minus")
                }
            }
        } label: {
            if workingMemberUid == uid {
                ProgressView()
            } else {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 32)
                    .contentShape(Rectangle())
            }
        }
        .disabled(workingMemberUid != nil)
        .accessibilityLabel("Options for \(name)")
    }

    /// Runs a member menu action. The chat and blocks listeners show the result.
    private func changeMember(_ uid: String, _ operation: @escaping () async throws -> Void) {
        memberError = nil
        workingMemberUid = uid
        Task {
            do {
                try await operation()
            } catch {
                memberError = error.localizedDescription
            }
            workingMemberUid = nil
        }
    }

    /// Compares with the shared style, not the shown one, so tapping the checked row still
    /// shares a style that only this device had. The chat listener shows the pending write
    /// right away and reverts it if the server rejects it.
    private func setThreadStyle(_ style: ThreadStyle) {
        guard style != sharedThreadStyle else { return }
        errorMessage = nil
        Task {
            do {
                try await chats.setThreadStyle(chatId: chat.id, style: style)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Opens the positioning screen with the photo. Nothing is uploaded until it is confirmed.
    private func prepareBackground(_ item: PhotosPickerItem) {
        let started = Date()
        saveBackground {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw MediaError.unreadable
            }
            // The same file that gets uploaded, so the previews show its real sharpness.
            let picked = try await Task.detached(priority: .userInitiated) {
                let jpeg = try ImageProcessor.prepareUpload(from: data).full.data
                guard let image = UIImage(data: jpeg)?.preparingForDisplay() else { throw MediaError.unreadable }
                return PickedBackground(jpeg: jpeg, image: image)
            }.value
            // A cover presented while the library is still closing can be dropped.
            let remaining = 0.6 - Date().timeIntervalSince(started)
            if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
            pickedBackground = picked
        }
    }

    /// The names and colors the positioning screen shows in its sample messages.
    private var backgroundSample: BackgroundSample {
        let uid = appSession.auth.userId
        let me = uid.flatMap { appSession.profile(for: $0) }
        let otherUid = chat.memberIds.first { $0 != uid }
        let other = otherUid.flatMap { appSession.profile(for: $0) }
        return BackgroundSample(
            title: appSession.title(for: chat),
            otherName: otherUid.flatMap { appSession.name(for: $0, in: chat) } ?? "Family member",
            otherColorHex: other?.avatarColor ?? AvatarPalette.colors[0],
            otherTextColorHex: other?.bubbleTextColor,
            myColorHex: me?.avatarColor,
            myTextColorHex: me?.bubbleTextColor
        )
    }

    /// Keeps going if the screen closes. The chat listener shows the result.
    private func saveBackground(_ operation: @escaping () async throws -> Void) {
        backgroundError = nil
        isSavingBackground = true
        let state = nameSave
        Task {
            do {
                try await operation()
            } catch {
                let message = "Couldn't change the background. \(error.localizedDescription)"
                if state.isClosed {
                    onSaveFailedAfterClose(message)
                } else {
                    backgroundError = message
                }
            }
            isSavingBackground = false
        }
    }

    /// Someone who just joined can be in both lists for a moment.
    private var openInvites: [GroupInvite] {
        invites.filter { !chat.memberIds.contains($0.uid) }
    }

    private var openJoinRequests: [String] {
        joinRequests.filter { !chat.memberIds.contains($0) }
    }

    private func personRow(_ uid: String) -> some View {
        HStack {
            AvatarView(
                name: appSession.name(for: uid, in: chat) ?? "Member",
                colorHex: appSession.profile(for: uid)?.avatarColor ?? AvatarPalette.colors[0],
                photoURL: appSession.profile(for: uid)?.photoURL,
                size: 32
            )
            VStack(alignment: .leading) {
                Text(appSession.name(for: uid, in: chat) ?? "Family member")
                if appSession.blockedUids.contains(uid) {
                    Text("Blocked")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    /// Keeps the members, open invites, join link and requests to join current while the sheet is open. A group name
    /// being typed is kept.
    private func startListening() {
        if chat.isGroup, invitesListener == nil {
            invitesListener = chats.listenToInvites(chatId: chat.id) { updated in
                invites = updated
                Task { await appSession.prefetchProfiles(uids: Set(updated.map(\.uid))) }
            }
        }
        if chat.isGroup, joinLinkListener == nil {
            joinLinkListener = chats.listenToJoinLink(chatId: chat.id) { joinCode = $0 }
            joinRequestsListener = chats.listenToJoinRequests(chatId: chat.id) { uids in
                joinRequests = uids
                Task { await appSession.prefetchProfiles(uids: Set(uids)) }
            }
        }
        guard chatListener == nil, let uid = appSession.auth.userId else { return }
        chatListener = chats.listenToChat(chatId: chat.id, uid: uid) { access in
            // Lost access: keep the last copy. The thread closes this screen.
            guard case .available(let updated) = access else { return }
            if updated.title != chat.title {
                title = ChatIdentity.groupTitleField(
                    entered: title,
                    previous: chat.title,
                    updated: updated.title
                )
            }
            chat = updated
            Task { await appSession.prefetchProfiles(for: [updated]) }
        }
    }

    private var nameChanged: Bool {
        chat.isGroup && ChatIdentity.groupTitleChanged(entered: title, current: chat.title)
    }

    /// Saves a changed group name, then closes. Stays open with the error if that fails.
    private func done() {
        guard nameChanged, !nameSave.isLeaving else {
            dismiss()
            return
        }
        nameError = nil
        isSavingName = true
        nameSave.isHandled = true
        let save = renameOperation()
        let state = nameSave
        let entered = title
        Task {
            do {
                let saved = try await save()
                chat.title = saved
                title = saved
                isSavingName = false
                if !state.isClosed { dismiss() }
            } catch {
                state.isHandled = false
                isSavingName = false
                let message = Self.saveNameErrorText(error, entered: entered)
                if state.isClosed {
                    onSaveFailedAfterClose(message)
                } else {
                    nameError = message
                }
            }
        }
    }

    /// Swiped down with an unsaved name: save it in the background. Skipped when Done
    /// already saved it (or is still saving) and when the person is leaving the group.
    private func saveNameAfterClose() {
        nameSave.isClosed = true
        guard nameChanged, !nameSave.isHandled, !nameSave.isLeaving else { return }
        nameSave.isHandled = true
        let save = renameOperation()
        let onFailure = onSaveFailedAfterClose
        let entered = title
        Task {
            do {
                _ = try await save()
            } catch {
                onFailure(Self.saveNameErrorText(error, entered: entered))
            }
        }
    }

    /// The rename with its values captured now, so it doesn't depend on this screen staying up.
    private func renameOperation() -> () async throws -> String {
        let chatId = chat.id
        let entered = title
        let memberNames = ChatIdentity.memberNamesForDefaultTitle(
            in: chat,
            profiles: appSession.publicProfiles
        )
        let chats = chats
        return { try await chats.renameGroup(chatId: chatId, title: entered, memberNames: memberNames) }
    }

    private static func saveNameErrorText(_ error: Error, entered: String) -> String {
        let name = entered.trimmingCharacters(in: .whitespacesAndNewlines)
        let what = name.isEmpty ? "the group name" : "the group name \"\(name)\""
        return "Couldn't save \(what). \(error.localizedDescription)"
    }

    private func inviteByPhone() {
        errorMessage = nil
        inviteStatus = nil
        guard let e164 = PhoneNumberNormalizer.normalize(phoneInput) else {
            errorMessage = "Enter a valid phone number."
            return
        }
        isWorking = true
        Task {
            do {
                guard let lookup = try await users.lookupPhone(e164) else {
                    errorMessage = UserRepositoryError.notRegistered(e164).localizedDescription
                    isWorking = false
                    return
                }
                try await directory.invite(chatId: chat.id, uid: lookup.uid)
                inviteStatus = "Invited \(lookup.displayName)."
                phoneInput = ""
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    /// Keeps going if the screen closes; a problem then shows in the chat.
    private func inviteContacts(_ picks: [ContactPick]) {
        guard !picks.isEmpty, !isInvitingContacts else { return }
        contactInvites.status = nil
        contactInvites.error = nil
        isInvitingContacts = true
        let state = nameSave
        let chatId = chat.id
        Task {
            let result = await contactInvites.inviting(
                picks: picks,
                ownPhone: appSession.auth.phoneNumber,
                memberIds: chat.memberIds,
                invitedIds: openInvites.map(\.uid),
                lookup: { try await users.lookupPhone($0) },
                invite: { try await directory.invite(chatId: chatId, uid: $0) }
            )
            contactInvites = result
            isInvitingContacts = false
            if state.isClosed, !state.isLeaving, let error = result.error {
                onSaveFailedAfterClose(error)
            }
        }
    }

    private func leave() {
        guard let uid = appSession.auth.userId, !isLeaving else { return }
        errorMessage = nil
        isLeaving = true
        nameSave.isLeaving = true
        onLeaving()
        Task {
            do {
                try await chats.leaveGroup(chatId: chat.id, uid: uid)
                appSession.removeLeftChat(id: chat.id)
                onLeft()
            } catch {
                nameSave.isLeaving = false
                isLeaving = false
                errorMessage = "Couldn't leave the group. Check your connection and try again."
            }
        }
    }
}

/// Where saving the group name stands. A class, so a save still running after the sheet
/// closed sees the current values.
private final class NameSaveState {
    var isHandled = false
    var isClosed = false
    var isLeaving = false
}
