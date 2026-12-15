import Foundation
import SQLite3

/// One person in the signed-in account's record, with their ties to it.
struct RelationPerson: Identifiable, Equatable {
    let id: String
    let handle: String
    let name: String
    let avatar: String
    let bio: String
    let blue: Bool
    let verified: Bool
    let protected: Bool
    let followers: Int?
    let following: Int?
    /// They follow the account (as last seen).
    let followsMe: Bool
    /// The account follows them (as last seen).
    let iFollow: Bool
    /// When they were first seen following the account, on the first page of its followers (so most likely new).
    let arrived: Date?
    /// When they were seen to no longer follow the account.
    let leftAt: Date?
    /// When the record first had them.
    let firstSeen: Date

    var mutual: Bool { followsMe && iFollow }
}

/// What the record holds for the account, and what X says the account has.
struct RelationSummary: Equatable {
    var followers = 0
    var following = 0
    var mutual = 0
    var verifiedFollowers = 0
    var fans = 0 // follow the account, not followed back
    var notBack = 0 // followed by the account, not following back
    var arrivedRecently = 0
    var leftRecently = 0
    /// X's own counts for the account, from its profile.
    var xFollowers: Int?
    var xFollowing: Int?
    var updated: Date?
}

/// The signed-in account's followers and following, kept on this Mac in a SQLite database and filled in as X's lists
/// of them pass through its page (nothing is fetched for it). Per account, by X's user id.
@MainActor
final class RelationStore: ObservableObject {
    /// Changes whenever the record changes, so views showing it read it again.
    @Published private(set) var revision = 0

    private var db: OpaquePointer?

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("XPostGrid", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("relations.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            NSLog("RELATIONS cannot open %@", path)
            db = nil
            return
        }
        execute("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS accounts (
                id TEXT PRIMARY KEY, handle TEXT NOT NULL, followers INTEGER, following INTEGER,
                since REAL NOT NULL, updated REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS users (
                id TEXT PRIMARY KEY, handle TEXT NOT NULL, name TEXT NOT NULL, avatar TEXT NOT NULL, bio TEXT NOT NULL,
                blue INTEGER NOT NULL, verified INTEGER NOT NULL, protected INTEGER NOT NULL,
                followers INTEGER, following INTEGER, updated REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS edges (
                owner TEXT NOT NULL, user TEXT NOT NULL, kind TEXT NOT NULL,
                first_seen REAL NOT NULL, last_seen REAL NOT NULL, arrived REAL, removed REAL,
                PRIMARY KEY (owner, user, kind));
            CREATE INDEX IF NOT EXISTS edges_owner ON edges (owner, kind);
            """)
    }

    // MARK: Recording

    /// The account's id, by its handle, once the record has seen it.
    func accountID(handle: String) -> String? {
        var id: String?
        query("SELECT id FROM accounts WHERE handle = ? COLLATE NOCASE ORDER BY updated DESC LIMIT 1", [handle]) { row in
            id = text(row, 0)
        }
        return id
    }

    /// X's response, as the page script sent it (PageScripts.swift), on the page at `path`. Only the signed-in
    /// account (handle `own`) is recorded: its profile, its lists, and anyone's ties to it as X says them.
    func record(json: String, path: String, own: String) {
        guard db != nil, let data = json.data(using: .utf8),
              let message = try? JSONDecoder().decode(RelationMessage.self, from: data) else { return }
        let now = Date().timeIntervalSince1970
        let pathHandle = path.split(separator: "/").first.map(String.init)?.lowercased()
        execute("BEGIN")
        defer {
            execute("COMMIT")
            revision += 1
        }
        if message.list == "profile" {
            for user in message.users where user.handle.lowercased() == own.lowercased() {
                run("""
                    INSERT INTO accounts (id, handle, followers, following, since, updated) VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET handle = excluded.handle, followers = excluded.followers,
                        following = excluded.following, updated = excluded.updated
                    """, [user.id, user.handle, user.followers, user.following, now, now])
            }
        }
        // The account's own list: on its own page, or by its id once known.
        var owner = accountID(handle: own)
        if message.list != "profile", let listOwner = message.owner {
            if owner == nil, pathHandle == own.lowercased() {
                run("INSERT OR IGNORE INTO accounts (id, handle, since, updated) VALUES (?, ?, ?, ?)",
                    [listOwner, own, now, now])
                owner = listOwner
            }
            guard listOwner == owner else { return }
        }
        guard let owner else { return }
        let since = sinceDate(owner) ?? now
        for user in message.users where user.id != owner {
            // What the list says, then what the person's own flags say (they are about the signed-in viewer).
            var followsMe = user.followsViewer
            var iFollow = user.viewerFollows
            switch message.list {
            case "followers", "verified": followsMe = true
            case "following": iFollow = true
            default: break
            }
            // Someone with no tie to the account is not kept; a tie the record had is ended below.
            if followsMe == true || iFollow == true { saveUser(user, now: now) }
            // Seen on the first page of the followers after the record began: most likely a new follower.
            let arrived = message.first && message.list != "profile" && now - since > 600
            if let followsMe { setEdge(owner, user.id, "follower", on: followsMe, now: now, arrived: arrived) }
            if let iFollow { setEdge(owner, user.id, "following", on: iFollow, now: now, arrived: false) }
        }
        run("UPDATE accounts SET updated = ? WHERE id = ?", [now, owner])
    }

    private func sinceDate(_ owner: String) -> Double? {
        var since: Double?
        query("SELECT since FROM accounts WHERE id = ?", [owner]) { since = sqlite3_column_double($0, 0) }
        return since
    }

    private func saveUser(_ user: RelationMessage.User, now: Double) {
        run("""
            INSERT INTO users (id, handle, name, avatar, bio, blue, verified, protected, followers, following, updated)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET handle = excluded.handle, name = excluded.name, avatar = excluded.avatar,
                bio = excluded.bio, blue = excluded.blue, verified = excluded.verified, protected = excluded.protected,
                followers = excluded.followers, following = excluded.following, updated = excluded.updated
            """, [user.id, user.handle, user.name, user.avatar, user.bio, user.blue, user.verified, user.protected,
                  user.followers, user.following, now])
    }

    /// A tie seen on (kept, or begun again) or seen off (ended, if the record had it).
    private func setEdge(_ owner: String, _ user: String, _ kind: String, on: Bool, now: Double, arrived: Bool) {
        if on {
            run("""
                INSERT INTO edges (owner, user, kind, first_seen, last_seen, arrived, removed) VALUES (?, ?, ?, ?, ?, ?, NULL)
                ON CONFLICT(owner, user, kind) DO UPDATE SET last_seen = excluded.last_seen,
                    arrived = CASE WHEN edges.removed IS NOT NULL THEN excluded.arrived ELSE edges.arrived END,
                    removed = NULL
                """, [owner, user, kind, now, now, arrived ? now : nil])
        } else {
            run("UPDATE edges SET removed = ?, last_seen = ? WHERE owner = ? AND user = ? AND kind = ? AND removed IS NULL",
                [now, now, owner, user, kind])
        }
    }

    // MARK: Reading

    /// Everyone the record has for the account: following it, followed by it, or having been either.
    func people(handle: String) -> [RelationPerson] {
        guard let owner = accountID(handle: handle) else { return [] }
        var people: [RelationPerson] = []
        query("""
            SELECT u.id, u.handle, u.name, u.avatar, u.bio, u.blue, u.verified, u.protected, u.followers, u.following,
                   f.removed IS NULL AND f.user IS NOT NULL, g.removed IS NULL AND g.user IS NOT NULL,
                   f.arrived, f.removed, MIN(IFNULL(f.first_seen, 1e12), IFNULL(g.first_seen, 1e12))
            FROM users u
            LEFT JOIN edges f ON f.owner = ?1 AND f.user = u.id AND f.kind = 'follower'
            LEFT JOIN edges g ON g.owner = ?1 AND g.user = u.id AND g.kind = 'following'
            WHERE f.user IS NOT NULL OR g.user IS NOT NULL
            """, [owner]) { row in
            people.append(RelationPerson(
                id: text(row, 0), handle: text(row, 1), name: text(row, 2), avatar: text(row, 3), bio: text(row, 4),
                blue: sqlite3_column_int(row, 5) != 0, verified: sqlite3_column_int(row, 6) != 0,
                protected: sqlite3_column_int(row, 7) != 0, followers: int(row, 8), following: int(row, 9),
                followsMe: sqlite3_column_int(row, 10) != 0, iFollow: sqlite3_column_int(row, 11) != 0,
                arrived: date(row, 12), leftAt: date(row, 13),
                firstSeen: Date(timeIntervalSince1970: sqlite3_column_double(row, 14))))
        }
        return people
    }

    /// How someone stands with the account, as the record has it.
    struct Tie: Equatable {
        var followsMe = false
        var iFollow = false
    }

    /// The ties of everyone the record has for the account, by handle (lowercased, without "@").
    func ties(handle: String) -> [String: Tie] {
        var ties: [String: Tie] = [:]
        for person in people(handle: handle) where person.followsMe || person.iFollow {
            ties[person.handle.lowercased()] = Tie(followsMe: person.followsMe, iFollow: person.iFollow)
        }
        return ties
    }

    func summary(handle: String, people: [RelationPerson]) -> RelationSummary {
        var summary = RelationSummary()
        let week = Date().addingTimeInterval(-7 * 86400)
        for person in people {
            if person.followsMe { summary.followers += 1 }
            if person.iFollow { summary.following += 1 }
            if person.mutual { summary.mutual += 1 }
            if person.followsMe && person.blue { summary.verifiedFollowers += 1 }
            if person.followsMe && !person.iFollow { summary.fans += 1 }
            if person.iFollow && !person.followsMe { summary.notBack += 1 }
            if person.followsMe, let arrived = person.arrived, arrived > week { summary.arrivedRecently += 1 }
            if !person.followsMe, let left = person.leftAt, left > week { summary.leftRecently += 1 }
        }
        if let owner = accountID(handle: handle) {
            query("SELECT followers, following, updated FROM accounts WHERE id = ?", [owner]) { row in
                summary.xFollowers = int(row, 0)
                summary.xFollowing = int(row, 1)
                summary.updated = date(row, 2)
            }
        }
        return summary
    }

    /// Forgets everything recorded for the account.
    func clear(handle: String) {
        guard let owner = accountID(handle: handle) else { return }
        execute("BEGIN")
        run("DELETE FROM edges WHERE owner = ?", [owner])
        run("DELETE FROM accounts WHERE id = ?", [owner])
        run("DELETE FROM users WHERE id NOT IN (SELECT user FROM edges)", [])
        execute("COMMIT")
        revision += 1
    }

    // MARK: SQLite

    private func execute(_ sql: String) {
        guard let db else { return }
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            NSLog("RELATIONS %@", error.map { String(cString: $0) } ?? "error")
            sqlite3_free(error)
        }
    }

    private func run(_ sql: String, _ values: [Any?]) {
        query(sql, values) { _ in }
    }

    private func query(_ sql: String, _ values: [Any?], row: (OpaquePointer) -> Void) {
        guard let db else { return }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            NSLog("RELATIONS %@", String(cString: sqlite3_errmsg(db)))
            return
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case let value as String: sqlite3_bind_text(statement, position, value, -1, transient)
            case let value as Bool: sqlite3_bind_int(statement, position, value ? 1 : 0)
            case let value as Int: sqlite3_bind_int64(statement, position, Int64(value))
            case let value as Double: sqlite3_bind_double(statement, position, value)
            default: sqlite3_bind_null(statement, position)
            }
        }
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW { row(statement); continue }
            if result != SQLITE_DONE { NSLog("RELATIONS %@", String(cString: sqlite3_errmsg(db))) }
            break
        }
    }

    private func text(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    private func int(_ row: OpaquePointer, _ column: Int32) -> Int? {
        sqlite3_column_type(row, column) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(row, column))
    }

    private func date(_ row: OpaquePointer, _ column: Int32) -> Date? {
        sqlite3_column_type(row, column) == SQLITE_NULL ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(row, column))
    }
}

/// What the page script sends for each of X's responses with people in it.
private struct RelationMessage: Decodable {
    struct User: Decodable {
        let id: String
        let handle: String
        let name: String
        let avatar: String
        let bio: String
        let blue: Bool
        let verified: Bool
        let protected: Bool
        let followers: Int?
        let following: Int?
        let followsViewer: Bool?
        let viewerFollows: Bool?
    }
    let list: String
    let owner: String?
    let first: Bool
    let users: [User]
}
