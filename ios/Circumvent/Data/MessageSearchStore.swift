import Foundation

/// Search indexes on this device, one file per chat, so a chat is read from the server only
/// once. In Caches: it's not backed up, and if iOS clears it, search builds it again.
struct MessageSearchStore: Sendable {
    /// In the folder name, so files written in an older format are not read.
    private static let version = 1

    let directory: URL

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MessageSearch", isDirectory: true)) {
        self.directory = directory
    }

    func load(uid: String, chatId: String) -> ChatSearchIndex? {
        guard let data = try? Data(contentsOf: file(uid: uid, chatId: chatId)) else { return nil }
        return try? JSONDecoder().decode(ChatSearchIndex.self, from: data)
    }

    func save(_ index: ChatSearchIndex, uid: String, chatId: String) {
        guard let data = try? JSONEncoder().encode(index) else { return }
        let file = file(uid: uid, chatId: chatId)
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    func remove(uid: String, chatId: String) {
        try? FileManager.default.removeItem(at: file(uid: uid, chatId: chatId))
    }

    /// Removes the files of chats that aren't in `chatIds`, and of other accounts.
    func removeAll(exceptUid uid: String, chatIds: Set<String>) {
        let keep = folder(uid: uid)
        for item in contents(of: directory) where item.lastPathComponent != keep.lastPathComponent {
            try? FileManager.default.removeItem(at: item)
        }
        let files = Set(chatIds.map { file(uid: uid, chatId: $0).lastPathComponent })
        for item in contents(of: keep) where !files.contains(item.lastPathComponent) {
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// On sign-out.
    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    private func folder(uid: String) -> URL {
        directory.appendingPathComponent("\(uid)-v\(Self.version)", isDirectory: true)
    }

    private func file(uid: String, chatId: String) -> URL {
        folder(uid: uid).appendingPathComponent("\(chatId).json")
    }
}
