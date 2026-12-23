import SwiftUI

/// Birthdays and events: all of them, or the ones shared with one chat.
struct EventsView: View {
    @Environment(AppSession.self) private var appSession
    /// nil shows every chat's, and the private ones.
    var chatId: String?

    @State private var list = EventList()
    @State private var editor: Editor?

    private enum Editor: Identifiable {
        case add
        case edit(FamilyEvent)

        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let event): return event.id
            }
        }

        var event: FamilyEvent? {
            if case .edit(let event) = self { return event }
            return nil
        }
    }

    var body: some View {
        content
            .appScreenBackground(grouped: true)
            .navigationTitle("Birthdays & Events")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { editor = .add } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add birthday or event")
                }
            }
            .sheet(item: $editor) { editor in
                EventEditorView(event: editor.event, chatId: chatId) { draft in
                    guard let uid = appSession.auth.userId else { return }
                    list.save(draft, replacing: editor.event, uid: uid)
                } onDelete: {
                    guard let uid = appSession.auth.userId, let event = editor.event else { return }
                    list.delete(event, uid: uid)
                }
            }
            .alert("Birthdays & Events", isPresented: Binding(
                get: { list.saveError != nil && editor == nil },
                set: { if !$0 { list.saveError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(list.saveError ?? "")
            }
            .onAppear(perform: start)
            .onChange(of: appSession.chatList.map(\.id)) { start() }
            .onDisappear { list.stop() }
    }

    private func start() {
        guard let uid = appSession.auth.userId else { return }
        list.start(
            uid: uid,
            chatIds: chatId.map { [$0] } ?? appSession.chatList.map(\.id),
            includesPersonal: chatId == nil
        )
    }

    @ViewBuilder
    private var content: some View {
        let now = Date()
        let (upcoming, past) = FamilyEvent.sorted(list.events, now: now)
        if upcoming.isEmpty && past.isEmpty && !list.hasLoadError {
            if list.isLoading {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("No Birthdays or Events", systemImage: "gift")
                } description: {
                    Text("Add one to get a reminder before it. You choose who else sees it.")
                } actions: {
                    Button("Add") { editor = .add }
                        .buttonStyle(.bordered)
                }
            }
        } else {
            List {
                if list.hasLoadError {
                    Section {
                        Label("Some birthdays and events couldn't be loaded.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.smallPrint)
                        Button("Try Again") {
                            list.stop()
                            start()
                        }
                    }
                }
                if !upcoming.isEmpty {
                    Section { rows(upcoming, now: now) }
                }
                if !past.isEmpty {
                    Section("Past Events") { rows(past, now: now) }
                }
            }
        }
    }

    private func rows(_ events: [FamilyEvent], now: Date) -> some View {
        ForEach(events) { event in
            Button { editor = .edit(event) } label: {
                EventRow(event: event, now: now, sharedWith: chatId == nil ? sharedWith(event) : nil)
            }
            .foregroundStyle(.primary)
        }
    }

    private func sharedWith(_ event: FamilyEvent) -> String {
        guard let chatId = event.chatId else { return "Only you" }
        return appSession.chatList.first { $0.id == chatId }.map(appSession.title(for:)) ?? "Chat"
    }
}

/// `EventsView` for every chat, in its own sheet.
struct EventsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            EventsView()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

private struct EventRow: View {
    let event: FamilyEvent
    let now: Date
    let sharedWith: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.kind == .birthday ? "\(event.title)'s birthday" : event.title)
                Text(when)
                    .font(.subheadline)
                    .foregroundStyle(Color.smallPrint)
                if let sharedWith {
                    Label(sharedWith, systemImage: event.chatId == nil ? "lock" : "person.2")
                        .font(.footnote)
                        .foregroundStyle(Color.smallPrint)
                }
            }
        } icon: {
            Image(systemName: event.kind == .birthday ? "gift" : "calendar")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var when: String {
        let date = event.date(now: now)
        let calendar = Calendar.gregorianCurrent
        let day: String
        if calendar.isDateInToday(date) {
            day = String(localized: "Today")
        } else if calendar.isDateInTomorrow(date) {
            day = String(localized: "Tomorrow")
        } else {
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            let style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
            day = date.formatted(sameYear || event.kind == .birthday ? style : style.year())
        }
        guard event.time != nil else { return day }
        return "\(day), \(date.formatted(date: .omitted, time: .shortened))"
    }
}

/// Adds or changes a birthday or event.
private struct EventEditorView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    /// The one being changed.
    let event: FamilyEvent?
    let onSave: (FamilyEventDraft) -> Void
    let onDelete: () -> Void

    @State private var draft: FamilyEventDraft
    @State private var confirmsDelete = false

    init(
        event: FamilyEvent?,
        chatId: String?,
        onSave: @escaping (FamilyEventDraft) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.event = event
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: event.map { FamilyEventDraft($0) } ?? FamilyEventDraft(chatId: chatId))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $draft.kind) {
                        Text("Birthday").tag(FamilyEvent.Kind.birthday)
                        Text("Event").tag(FamilyEvent.Kind.event)
                    }
                    .pickerStyle(.segmented)
                    TextField(draft.kind == .birthday ? "Whose birthday?" : "Event name", text: $draft.title)
                        .onChange(of: draft.title) { _, title in
                            var short = title
                            while short.utf16.count > FamilyEvent.maxTitleLength { short.removeLast() }
                            if short != title { draft.title = short }
                        }
                }

                Section {
                    if draft.kind == .birthday { birthdayPickers } else { eventPickers }
                } footer: {
                    if isPast {
                        Text("This date has passed. Pick a later one.").foregroundStyle(.red)
                    }
                }

                Section {
                    Picker("Reminder", selection: reminder) {
                        ForEach(FamilyEvent.Reminder.choices(hasTime: draft.usesTime), id: \.self) {
                            Text($0.label(hasTime: draft.usesTime)).tag($0)
                        }
                    }
                } footer: {
                    if !isPast { Text(reminderNote).foregroundStyle(Color.smallPrint) }
                }

                Section {
                    if canChangeSharing {
                        Picker("Share with", selection: $draft.chatId) {
                            Text("Only me").tag(String?.none)
                            ForEach(shareableChats) { chat in
                                Text(appSession.title(for: chat)).tag(String?.some(chat.id))
                            }
                        }
                    } else {
                        LabeledContent("Shared with", value: chatTitle)
                    }
                } footer: {
                    Text(draft.chatId == nil
                         ? "Only you see it and get the reminder."
                         : "Everyone in this chat can see and change it. They get the reminder too, unless they muted the chat.")
                        .foregroundStyle(Color.smallPrint)
                }

                if event != nil {
                    Section {
                        Button("Delete", role: .destructive) { confirmsDelete = true }
                            .confirmationDialog(
                                draft.kind == .birthday ? "Delete this birthday?" : "Delete this event?",
                                isPresented: $confirmsDelete,
                                titleVisibility: .visible
                            ) {
                                Button("Delete", role: .destructive) {
                                    onDelete()
                                    dismiss()
                                }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                if event?.chatId != nil {
                                    Text("It's deleted for everyone in the chat.")
                                }
                            }
                    }
                }
            }
            .appScreenBackground(grouped: true)
            .navigationTitle(event == nil ? "Add" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(draft.trimmedTitle.isEmpty || isPast)
                }
            }
        }
    }

    /// Month and day only; the year isn't asked for.
    @ViewBuilder
    private var birthdayPickers: some View {
        Picker("Month", selection: $draft.month) {
            ForEach(1...12, id: \.self) { month in
                Text(Calendar.gregorianCurrent.standaloneMonthSymbols[month - 1]).tag(month)
            }
        }
        .onChange(of: draft.month) { _, month in
            draft.day = min(draft.day, FamilyEvent.daysIn(month: month))
        }
        Picker("Day", selection: $draft.day) {
            ForEach(1...FamilyEvent.daysIn(month: draft.month), id: \.self) { day in
                Text(day.formatted()).tag(day)
            }
        }
    }

    @ViewBuilder
    private var eventPickers: some View {
        DatePicker("Date", selection: $draft.eventDate, displayedComponents: .date)
        Toggle("Add a time", isOn: $draft.hasTime)
            .tint(.accentFill)
        if draft.hasTime {
            DatePicker("Time", selection: $draft.eventDate, displayedComponents: .hourAndMinute)
        }
    }

    /// Adding or removing the time changes which reminders there are.
    private var reminder: Binding<FamilyEvent.Reminder> {
        Binding(
            get: { draft.reminder.adjusted(hasTime: draft.usesTime) },
            set: { draft.reminder = $0 }
        )
    }

    private var entered: FamilyEvent {
        draft.event(id: event?.id ?? "", uid: appSession.auth.userId ?? "", replacing: event)
    }

    private var isPast: Bool { entered.isPast(now: Date()) }

    private var reminderNote: String {
        guard let next = entered.nextReminder(after: Date()) else {
            return "It's too late for this reminder, so there won't be one."
        }
        return "Next reminder: \(next.formatted(date: .long, time: .shortened))"
    }

    /// Only whoever added it decides where it's shared.
    private var canChangeSharing: Bool {
        event == nil || event?.createdBy == appSession.auth.userId
    }

    /// Without 1:1 chats with someone this person blocked: nothing can be added there.
    private var shareableChats: [Chat] {
        appSession.chatList.filter { chat in
            chat.id == draft.chatId || chat.isGroup
                || !chat.memberIds.contains(where: appSession.blockedUids.contains)
        }
    }

    private var chatTitle: String {
        appSession.chatList.first { $0.id == draft.chatId }.map(appSession.title(for:)) ?? "This chat"
    }
}
