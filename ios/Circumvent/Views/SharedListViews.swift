import SwiftUI
import FirebaseFirestore

/// The chat's shared lists. Everyone in the chat sees the same ones and can change them.
struct SharedListsView: View {
    let chatId: String

    @Environment(AppSession.self) private var appSession
    @State private var content: SharedListContent<SharedList> = .loading
    @State private var listener: ListenerRegistration?
    @State private var showNewList = false
    @State private var newTitle = ""
    @State private var deleteTarget: SharedList?
    @State private var errorMessage: String?

    private let repository = SharedListRepository()

    var body: some View {
        SharedListContentView(content: content, retry: restart) { lists in
            List {
                SharedListErrorSection(message: errorMessage)
                ForEach(lists) { list in
                    NavigationLink {
                        SharedListView(chatId: chatId, list: SharedListLink(id: list.id, title: list.title))
                    } label: {
                        Label(list.title, systemImage: "checklist")
                    }
                    .swipeActions {
                        // Not the destructive role: the row must stay until this is confirmed.
                        Button("Delete") { deleteTarget = list }
                            .tint(.red)
                    }
                }
            }
            .overlay {
                if lists.isEmpty {
                    ContentUnavailableView {
                        Label("No Lists", systemImage: "checklist")
                    } description: {
                        Text("Make a list, such as groceries, that everyone in this chat can add to and check off.")
                    } actions: {
                        Button("New List", action: startNewList)
                    }
                }
            }
        }
        .appScreenBackground(grouped: true)
        .navigationTitle("Lists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: startNewList) {
                    Label("New List", systemImage: "plus")
                }
            }
        }
        .alert("New List", isPresented: $showNewList) {
            TextField("Name, such as Groceries", text: $newTitle)
            Button("Create", action: createList)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everyone in this chat can see and change it.")
        }
        .confirmationDialog(
            "Delete \"\(deleteTarget?.title ?? "")\"?",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible,
            presenting: deleteTarget
        ) { list in
            Button("Delete List", role: .destructive) {
                run { try await repository.deleteList(chatId: chatId, listId: list.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This deletes the list and its items for everyone in this chat.")
        }
        .onAppear(perform: startListening)
        .onDisappear(perform: stopListening)
    }

    private func startNewList() {
        newTitle = ""
        showNewList = true
    }

    private func createList() {
        guard let uid = appSession.auth.userId,
              let title = SharedList.entry(newTitle, limit: SharedList.maximumTitleLength) else { return }
        run { try await repository.createList(chatId: chatId, title: title, uid: uid) }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        errorMessage = nil
        Task {
            do {
                try await operation()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startListening() {
        guard listener == nil else { return }
        listener = repository.listenToLists(chatId: chatId) { content = $0 }
    }

    private func stopListening() {
        listener?.remove()
        listener = nil
    }

    private func restart() {
        stopListening()
        content = .loading
        startListening()
    }
}

/// One shared list: add items at the top, tap to check off, swipe to remove.
struct SharedListView: View {
    let chatId: String
    let list: SharedListLink

    @Environment(AppSession.self) private var appSession
    @State private var content: SharedListContent<SharedListItem> = .loading
    @State private var listeners: [ListenerRegistration] = []
    @State private var isDeleted = false
    @State private var newItem = ""
    @State private var errorMessage: String?
    @FocusState private var isAdding: Bool

    private let repository = SharedListRepository()

    var body: some View {
        Group {
            if isDeleted {
                ContentUnavailableView(
                    "List Deleted",
                    systemImage: "checklist",
                    description: Text("Someone in this chat deleted this list.")
                )
            } else {
                SharedListContentView(content: content, retry: restart) { items in
                    itemList(items)
                }
            }
        }
        .appScreenBackground(grouped: true)
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: startListening)
        .onDisappear(perform: stopListening)
        .onChange(of: content) { _, content in
            guard case .loaded(let items) = content else { return }
            Task { await appSession.prefetchProfiles(uids: Set(items.compactMap(\.doneBy))) }
        }
    }

    private func itemList(_ items: [SharedListItem]) -> some View {
        List {
            SharedListErrorSection(message: errorMessage)
            Section {
                HStack {
                    TextField("Add an item", text: $newItem)
                        .focused($isAdding)
                        .submitLabel(.done)
                        .onSubmit(addItem)
                    Button(action: addItem) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .frame(minWidth: 44, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(entry == nil)
                    .accessibilityLabel("Add item")
                }
            } footer: {
                if items.isEmpty {
                    Text("Nothing on this list yet.")
                        .foregroundStyle(Color.smallPrint)
                }
            }
            if !items.isEmpty {
                Section {
                    ForEach(items) { item in
                        row(item)
                    }
                }
            }
        }
        .animation(.default, value: items)
    }

    private func row(_ item: SharedListItem) -> some View {
        Button {
            toggle(item)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isDone ? Color.accentColor : Color.smallPrint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text)
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? Color.smallPrint : Color.primary)
                    if let name = doneByName(item) {
                        Text("Checked off by \(name)")
                            .font(.caption)
                            .foregroundStyle(Color.smallPrint)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(item.isDone ? .isSelected : [])
        .accessibilityHint(item.isDone ? "Unchecks the item." : "Checks off the item.")
        .swipeActions {
            Button("Remove", role: .destructive) {
                run { try await repository.removeItem(chatId: chatId, listId: list.id, itemId: item.id) }
            }
        }
    }

    private func doneByName(_ item: SharedListItem) -> String? {
        guard item.isDone, let uid = item.doneBy else { return nil }
        return uid == appSession.auth.userId ? "you" : appSession.name(for: uid, inChatId: chatId)
    }

    private var entry: String? {
        SharedList.entry(newItem, limit: SharedListItem.maximumTextLength)
    }

    /// Keeps the keyboard up, so several items can be typed in a row.
    private func addItem() {
        guard let uid = appSession.auth.userId, let text = entry else { return }
        newItem = ""
        isAdding = true
        run { try await repository.addItem(chatId: chatId, listId: list.id, text: text, uid: uid) }
    }

    private func toggle(_ item: SharedListItem) {
        guard let uid = appSession.auth.userId else { return }
        run {
            try await repository.setDone(!item.isDone, chatId: chatId, listId: list.id, itemId: item.id, uid: uid)
        }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        errorMessage = nil
        Task {
            do {
                try await operation()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startListening() {
        guard listeners.isEmpty else { return }
        listeners = [
            repository.listenToItems(chatId: chatId, listId: list.id) { content = $0 },
            repository.listenForDeletion(chatId: chatId, listId: list.id) { isDeleted = true }
        ]
    }

    private func stopListening() {
        listeners.forEach { $0.remove() }
        listeners = []
    }

    private func restart() {
        stopListening()
        content = .loading
        startListening()
    }
}

/// The loading, offline and error states both list screens share.
private struct SharedListContentView<Element: Equatable, Loaded: View>: View {
    let content: SharedListContent<Element>
    let retry: () -> Void
    @ViewBuilder let loaded: ([Element]) -> Loaded

    var body: some View {
        switch content {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let elements):
            loaded(elements)
        case .waitingForServer:
            // Normally over in a moment; stays up while offline.
            ProgressView("Waiting for connection…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            ContentUnavailableView {
                Label("Couldn't Load", systemImage: "exclamationmark.triangle")
            } actions: {
                Button("Try Again", action: retry)
            }
        }
    }
}

private struct SharedListErrorSection: View {
    let message: String?

    var body: some View {
        if let message {
            Section {
                Text(message).foregroundStyle(.red)
            }
        }
    }
}
