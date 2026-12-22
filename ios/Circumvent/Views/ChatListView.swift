import SwiftUI

struct ChatListView: View {
    @Environment(AuthSession.self) private var authSession

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "No chats yet",
                systemImage: "bubble.left.and.bubble.right",
                description: Text("Your family conversations will show up here.")
            )
            .navigationTitle("Chats")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sign out") {
                        try? authSession.signOut()
                    }
                }
            }
        }
    }
}

#Preview {
    ChatListView()
        .environment(AuthSession())
}
