import Foundation

/// For development: real posts from the home timeline, kept on this Mac so the workbench has real posts to work
/// with instead of made-up ones. The first `limit` posts the home timeline shows are kept (one per card, the
/// card's first), then it stops; delete the file to collect again.
///
/// The file is in Application Support, not in the project: these are other people's posts.
@MainActor
enum DevPostCache {
    static let limit = 40

    static let file: URL = URL.applicationSupportDirectory
        .appending(path: "XPostGrid", directoryHint: .isDirectory)
        .appending(path: "dev-posts.json")

    private static var posts: [FeedPost] = load()

    /// The kept posts, for the workbench's queue; none until some have been kept.
    static var queued: [QueuedPost] { posts.map(QueuedPost.init(feed:)) }

    /// Keeps the first post of each card not kept yet, until there are `limit`, and writes them out if any were new.
    static func record(_ cards: [FeedCard]) {
        guard posts.count < limit else { return }
        var known = Set(posts.map(\.path))
        var added = false
        for card in cards {
            guard posts.count < limit else { break }
            guard let post = card.members.first, post.author != nil, !known.contains(post.path) else { continue }
            posts.append(post)
            known.insert(post.path)
            added = true
        }
        if added { save() }
    }

    private static func load() -> [FeedPost] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([FeedPost].self, from: data)) ?? []
    }

    private static func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(posts).write(to: file, options: .atomic)
            NSLog("XPostGrid: kept %d of %d posts for development in %@", posts.count, limit, file.path)
        } catch {
            NSLog("XPostGrid: could not keep posts for development: %@", String(describing: error))
        }
    }
}
