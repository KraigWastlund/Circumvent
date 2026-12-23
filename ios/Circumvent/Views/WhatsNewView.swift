import SwiftUI

/// Settings > What's New: each build's notes for users, newest first.
struct WhatsNewView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("Current version", value: AppVersion.display)
            }
            ForEach(ReleaseNotes.all) { note in
                Section {
                    Text(verbatim: note.notes)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                } header: {
                    HStack {
                        Text(verbatim: "Build \(note.build)")
                        Spacer()
                        if let day = note.day {
                            Text(day, format: .dateTime.year().month(.abbreviated).day())
                        }
                    }
                    .textCase(nil)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .appScreenBackground(grouped: true)
        .navigationTitle("What's New")
        .navigationBarTitleDisplayMode(.inline)
    }
}
