import CryptoKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions
import Foundation

/// Reads and writes the encrypted text of messages with the keys of the user's chats.
///
/// The `getChatKeys` function gives a member the keys of their chats. They are kept in the
/// keychain, so chats can be read and written offline. When a chat's key is missing, it is
/// asked for, and `observe` tells when text that couldn't be read now can be.
final class ChatKeys: @unchecked Sendable {
    static let shared = ChatKeys()

    struct Response: Decodable, Sendable {
        var keys: [String: String]
        var encrypt: Bool
    }

    private let store: ChatKeyStore
    private let fetch: @Sendable () async throws -> Response
    private let currentUid: @Sendable () -> String?
    private let retryDelay: TimeInterval
    private static let maxRetries = 8
    private static let maxAge: TimeInterval = 3600

    private let lock = NSLock()
    // Everything below is only used with the lock held.
    private var keyring: ChatKeyring?
    private var isLoaded = false
    private var missing: Set<String> = []
    private var isFetching = false
    private var fetchAgain = false
    private var retries = 0
    private var retryTask: Task<Void, Never>?
    private var observers: [UUID: () -> Void] = [:]

    init(
        store: ChatKeyStore = .keychain,
        retryDelay: TimeInterval = 2,
        currentUid: @escaping @Sendable () -> String? = { Auth.auth().currentUser?.uid },
        fetch: @escaping @Sendable () async throws -> Response = {
            try await Functions.functions()
                .httpsCallable("getChatKeys", requestAs: [String: String].self, responseAs: Response.self)
                .call([:])
        }
    ) {
        self.store = store
        self.retryDelay = retryDelay
        self.currentUid = currentUid
        self.fetch = fetch
    }

    // MARK: - Text

    /// The readable form of stored text, or nil when it can't be read (yet).
    func open(_ stored: String, chatId: String) -> String? {
        guard MessageCipher.isSealed(stored) else { return stored }
        guard let key = lock.withLock({ loadedKeyring()?.key(for: chatId) }) else {
            need(chatId)
            return nil
        }
        return MessageCipher.open(stored, key: key)
    }

    /// Whether `stored` can't be read only because the chat's key isn't here yet.
    func isWaitingForKey(_ stored: Any?, chatId: String) -> Bool {
        guard let stored = stored as? String, MessageCipher.isSealed(stored) else { return false }
        return !hasKey(chatId)
    }

    /// Waits a moment for the chat's key if new messages need one, such as in a new chat.
    func prepare(chatId: String) async {
        let isReady = lock.withLock {
            loadedKeyring().map { !$0.encrypts || $0.keys[chatId] != nil } ?? false
        }
        guard !isReady else { return }
        await waitForKey(chatId)
    }

    func waitForKey(_ chatId: String) async {
        need(chatId)
        let deadline = Date().addingTimeInterval(3)
        while !hasKey(chatId), lock.withLock({ isFetching }), Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// What to store for `text`; see `ChatKeyring.textToStore`.
    func textToStore(_ text: String, chatId: String) throws -> String {
        try lock.withLock { loadedKeyring() }?.textToStore(text, chatId: chatId) ?? text
    }

    // MARK: - Keys

    /// Calls back on the main queue whenever the keys changed. Returns how to stop.
    func observe(_ onChange: @escaping () -> Void) -> () -> Void {
        let id = UUID()
        lock.withLock { observers[id] = onChange }
        return { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.observers[id] = nil }
        }
    }

    /// Asks for a chat's key if it isn't here. Asking again while it's on its way does nothing.
    func need(_ chatId: String) {
        let isNew = lock.withLock {
            loadedKeyring()?.keys[chatId] == nil && missing.insert(chatId).inserted
        }
        if isNew { request() }
    }

    /// For sign-in, and when the app comes to the front: new chats, and whether to encrypt.
    func refresh(force: Bool = false) {
        let isDue = lock.withLock {
            retries = 0
            guard !force, missing.isEmpty, let keyring = loadedKeyring() else { return true }
            return Date().timeIntervalSince(keyring.fetchedAt) > Self.maxAge
        }
        if isDue { request() }
    }

    /// On sign-out.
    func forget() {
        lock.withLock {
            keyring = nil
            isLoaded = true
            missing = []
            retries = 0
            fetchAgain = false
            retryTask?.cancel()
            retryTask = nil
            store.save(nil)
        }
    }

    private func hasKey(_ chatId: String) -> Bool {
        lock.withLock { loadedKeyring()?.keys[chatId] != nil }
    }

    /// Only with the lock held.
    private func loadedKeyring() -> ChatKeyring? {
        if !isLoaded {
            do {
                keyring = try store.load()
                isLoaded = true
            } catch {
                // The keychain is locked. Tried again next time.
            }
        }
        return keyring
    }

    private func request() {
        let starts = lock.withLock {
            guard !isFetching else {
                fetchAgain = true
                return false
            }
            isFetching = true
            retryTask?.cancel()
            retryTask = nil
            return true
        }
        if starts { Task { await self.fetchKeys() } }
    }

    private func fetchKeys() async {
        let uid = currentUid()
        let response = uid == nil ? nil : try? await fetch()
        let isSameUser = uid != nil && currentUid() == uid

        let (hasChanged, repeats) = lock.withLock {
            isFetching = false
            var changed = false
            if let uid, let response, isSameUser {
                let old = loadedKeyring()
                let new = ChatKeyring(
                    uid: uid,
                    keys: response.keys.compactMapValues { Data(base64Encoded: $0) },
                    encrypts: response.encrypt,
                    fetchedAt: Date()
                )
                changed = old?.keys != new.keys
                keyring = new
                isLoaded = true
                store.save(new)
                missing.subtract(new.keys.keys)
            }
            let repeats = fetchAgain
            fetchAgain = false
            if !repeats, uid != nil, response == nil || !missing.isEmpty { scheduleRetry() }
            return (changed, repeats)
        }
        if repeats { request() }
        if hasChanged { DispatchQueue.main.async { self.notify() } }
    }

    private func notify() {
        lock.withLock { Array(observers.values) }.forEach { $0() }
    }

    /// Only with the lock held. After the last try it waits for `refresh`.
    private func scheduleRetry() {
        guard retries < Self.maxRetries else { return }
        let delay = retryDelay * pow(2, Double(retries))
        retries += 1
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.request()
        }
    }
}

/// A Firestore listener that repeats its last snapshot when the chat keys change, so text that
/// couldn't be read shows up. Used on the main queue, like Firestore's callbacks.
final class KeyedListener: NSObject, ListenerRegistration {
    private var listener: ListenerRegistration?
    private var stopObserving: (() -> Void)?
    private var repeatLast: (() -> Void)?

    static func listen<Snapshot>(
        keys: ChatKeys = .shared,
        onChange: @escaping (Snapshot?, Error?) -> Void,
        attach: (@escaping (Snapshot?, Error?) -> Void) -> ListenerRegistration
    ) -> ListenerRegistration {
        let keyed = KeyedListener()
        keyed.stopObserving = keys.observe { [weak keyed] in keyed?.repeatLast?() }
        keyed.listener = attach { [weak keyed] snapshot, error in
            keyed?.repeatLast = snapshot.map { snapshot in { onChange(snapshot, nil) } }
            onChange(snapshot, error)
        }
        return keyed
    }

    func remove() {
        listener?.remove()
        listener = nil
        stopObserving?()
        stopObserving = nil
        repeatLast = nil
    }

    deinit { stopObserving?() }
}
