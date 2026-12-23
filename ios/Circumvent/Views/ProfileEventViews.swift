import SwiftUI

/// This person's own birthday and events, from Settings. All optional, and each one is only
/// shared with the chats they turn on.
struct ProfileEventsView: View {
    @Environment(AppSession.self) private var appSession
    @State private var list = EventList()
    @State private var editor: Editor?

    private struct Editor: Identifiable {
        let id = UUID()
        /// The one being changed.
        var event: FamilyEvent?
        var draft: FamilyEventDraft
    }

    var body: some View {
        let now = Date()
        let mine = FamilyEvent.sorted(list.events.filter(\.isOwnProfileEntry), now: now)
        let birthdays = mine.upcoming.filter { $0.kind == .birthday }
        let events = mine.upcoming.filter { $0.kind == .event }
        List {
            if list.hasLoadError {
                Section {
                    Label("Your birthday and events couldn't be loaded.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.smallPrint)
                    Button("Try Again") {
                        list.stop()
                        start()
                    }
                }
            }
            Section {
                rows(birthdays, now: now)
                // Not while loading, or a second one could be added.
                if birthdays.isEmpty, !list.isLoading, !list.hasLoadError {
                    Button("Add My Birthday") { add(.birthday) }
                }
            } header: {
                Text("Birthday")
            } footer: {
                Text("Just the month and day, not the year.")
                    .foregroundStyle(Color.smallPrint)
            }
            Section {
                rows(events, now: now)
                Button("Add Event") { add(.event) }
            } header: {
                Text("Events")
            } footer: {
                Text("This is optional. Nobody else sees any of it unless you turn on a chat to share it with.")
                    .foregroundStyle(Color.smallPrint)
            }
            if !mine.past.isEmpty {
                Section("Past Events") { rows(mine.past, now: now) }
            }
        }
        .appScreenBackground(grouped: true)
        .navigationTitle("My Birthday & Events")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { editor in
            EventEditorView(event: editor.event, draft: editor.draft) { draft in
                guard let uid = appSession.auth.userId else { return }
                list.save(draft, replacing: editor.event, uid: uid)
            } onDelete: {
                guard let uid = appSession.auth.userId, let event = editor.event else { return }
                list.delete(event, uid: uid)
            }
        }
        .alert("My Birthday & Events", isPresented: Binding(
            get: { list.saveError != nil && editor == nil },
            set: { if !$0 { list.saveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(list.saveError ?? "")
        }
        .onAppear(perform: start)
        .onDisappear { list.stop() }
    }

    private func start() {
        guard let uid = appSession.auth.userId else { return }
        list.start(uid: uid, chatIds: [])
    }

    private func add(_ kind: FamilyEvent.Kind) {
        editor = Editor(draft: .profileEntry(kind, name: appSession.profile?.displayName ?? ""))
    }

    private func rows(_ events: [FamilyEvent], now: Date) -> some View {
        ForEach(events) { event in
            Button { editor = Editor(event: event, draft: FamilyEventDraft(event)) } label: {
                EventRow(event: event, now: now, sharedWith: appSession.sharedWithLabel(for: event))
            }
            .foregroundStyle(.primary)
        }
    }
}
