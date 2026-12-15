import AppKit
import Combine
import Foundation

/// The signed-in account's replies, as X's pages sent them while it was used (its Replies tab scrolled, a post's
/// conversation opened): to whom, when, and how each was received. Nothing is asked of X for it. Kept on this Mac,
/// in ~/Library/Application Support/XPostGrid/replies.json, the latest counts of each reply as last seen.
@MainActor
final class ReplyLog: ObservableObject {
    struct Reply: Codable, Equatable {
        /// The account that wrote it (lowercased handle), so another account's replies are kept apart.
        let owner: String
        /// Whom it answers (lowercased handle).
        let to: String
        /// When it was posted, in seconds since 1970; 0 if X did not say.
        let at: Double
        var replies: Int
        var reposts: Int
        var likes: Int
        var views: Int
    }

    struct Person: Codable, Equatable {
        var name: String?
        var avatar: String?
    }

    @Published private(set) var replies: [String: Reply] = [:]
    @Published private(set) var people: [String: Person] = [:]

    private var saving: AnyCancellable?
    private var quitting: NSObjectProtocol?

    init() {
        restore()
        saving = objectWillChange
            .debounce(for: .seconds(3), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.save() }
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    private struct Sent: Decodable {
        struct Found: Decodable {
            let by: String
            let to: String
            let at: Double
            let replies: Int
            let reposts: Int
            let likes: Int
            let views: Int
        }
        let replies: [String: Found]
        let people: [String: Person]
    }

    /// Takes in what a page of X sent (see PageScripts.swift): of the replies in it, the account's own (`owner`).
    func learn(_ json: String, owner: String) {
        guard let sent = try? JSONDecoder().decode(Sent.self, from: Data(json.utf8)) else { return }
        let owner = owner.lowercased()
        var replies = self.replies
        var people = self.people
        for (id, found) in sent.replies where found.by == owner && found.to != owner {
            let reply = Reply(owner: owner, to: found.to, at: found.at, replies: found.replies, reposts: found.reposts,
                              likes: found.likes, views: max(found.views, replies[id]?.views ?? 0))
            replies[id] = reply
            if let person = sent.people[found.to] {
                var known = people[found.to] ?? Person()
                known.name = person.name ?? known.name
                known.avatar = person.avatar ?? known.avatar
                people[found.to] = known
            }
        }
        if replies != self.replies { self.replies = replies }
        if people != self.people { self.people = people }
    }

    /// Forgets the account's replies recorded on this Mac.
    func clear(owner: String) {
        let owner = owner.lowercased()
        replies = replies.filter { $0.value.owner != owner }
    }

    // MARK: Saving

    private struct Saved: Codable {
        var replies: [String: Reply]
        var people: [String: Person]
    }

    private static var file: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("XPostGrid", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("replies.json")
    }

    private func save() {
        // Only the people some reply answers.
        let answered = Set(replies.values.map(\.to))
        let saved = Saved(replies: replies, people: people.filter { answered.contains($0.key) })
        do {
            try JSONEncoder().encode(saved).write(to: Self.file, options: .atomic)
        } catch {
            NSLog("REPLIES cannot save: %@", "\(error)")
        }
    }

    private func restore() {
        guard let data = try? Data(contentsOf: Self.file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        replies = saved.replies
        people = saved.people
    }
}
