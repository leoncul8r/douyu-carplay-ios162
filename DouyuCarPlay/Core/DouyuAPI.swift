import Foundation

struct RoomSnapshot {
    let rid: String
    let nickname: String
    let roomName: String
    let category: String
    let popularity: String
    let coverURL: String
    let isLive: Bool
}

/// Reads Douyu data from the logged-in mobile H5 pages.
/// Douyu has no public API, so every endpoint here is best-effort parsing of
/// mobile HTML / embedded SSR JSON and can be updated without touching the UI.
enum DouyuAPI {
    static func fetchRoom(rid: String) async -> RoomSnapshot? {
        guard let (data, _) = try? await URLSession.shared.data(for: DouyuAuth.shared.makeRequest(url: DYCConstants.roomURL(rid))),
              let html = String(data: data, encoding: .utf8) else {
            return nil
        }
        return parseRoom(html: html, rid: rid)
    }

    static func parseRoom(html: String, rid: String) -> RoomSnapshot? {
        // Locate the SSR room JSON block that starts with "rid":<rid>
        let escaped = NSRegularExpression.escapedPattern(for: rid)
        let anchor = try? NSRegularExpression(pattern: "\"rid\":\(escaped)", options: [])
        let ns = html as NSString
        var window = html
        if let anchor, let match = anchor.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
            let start = max(0, match.range.location - 200)
            let end = min(ns.length, match.range.location + 3500)
            window = ns.substring(with: NSRange(location: start, length: end - start))
        }
        let nickname = firstString(in: window, key: "nickname") ?? ""
        let roomName = firstString(in: window, key: "roomName") ?? ""
        let category = firstString(in: window, key: "cate2Name") ?? ""
        let popularity = firstString(in: window, key: "hn") ?? ""
        let coverURL = firstString(in: window, key: "roomSrc") ?? ""
        let isLive = firstInt(in: window, key: "isLive") == 1
        guard !nickname.isEmpty || !roomName.isEmpty else { return nil }
        return RoomSnapshot(
            rid: rid,
            nickname: unescape(nickname),
            roomName: unescape(roomName),
            category: unescape(category),
            popularity: unescape(popularity),
            coverURL: unescape(coverURL).replacingOccurrences(of: "\\/", with: "/"),
            isLive: isLive
        )
    }

    /// Best-effort discovery of followed room IDs from logged-in H5 endpoints.
    /// Returns nil when nothing parsable is returned so local cache is preserved.
    static func fetchFollowedRIDs() async -> [String]? {
        let candidates = [
            "https://m.douyu.com/api/room/follow/list",
            "https://m.douyu.com/user/follow",
            "https://m.douyu.com/my/follow"
        ]
        var collected: [String] = []
        for urlString in candidates {
            guard let url = URL(string: urlString),
                  let (data, response) = try? await URLSession.shared.data(for: DouyuAuth.shared.makeRequest(url: url)),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let text = String(data: data, encoding: .utf8),
                  !text.contains("当前页面不存在") else { continue }
            let rids = extractRIDs(from: text)
            if !rids.isEmpty {
                for rid in rids where !collected.contains(rid) { collected.append(rid) }
                break
            }
        }
        return collected.isEmpty ? nil : collected
    }

    /// Refreshes followed streamers' live status and metadata, then syncs favorites.
    @MainActor
    static func refreshFollowed() async {
        let store = SharedStore.shared
        var rids = Set(store.followed.map { $0.rid })
        rids.formUnion(store.favorites.map { $0.rid })
        if let discovered = await fetchFollowedRIDs() {
            rids.formUnion(discovered)
        }

        let snapshots = await withTaskGroup(of: RoomSnapshot?.self) { group in
            for rid in rids {
                group.addTask { await fetchRoom(rid: rid) }
            }
            var result: [RoomSnapshot] = []
            for await snapshot in group {
                if let snapshot { result.append(snapshot) }
            }
            return result
        }

        var updated: [FollowedStreamer] = []
        for snapshot in snapshots.sorted(by: { $0.rid < $1.rid }) {
            let existing = store.followed.first(where: { $0.rid == snapshot.rid })
            updated.append(FollowedStreamer(
                rid: snapshot.rid,
                nickname: snapshot.nickname.isEmpty ? (existing?.nickname ?? snapshot.rid) : snapshot.nickname,
                roomName: snapshot.roomName,
                category: snapshot.category,
                popularity: snapshot.popularity,
                coverURL: snapshot.coverURL,
                avatarURL: existing?.avatarURL ?? "",
                isLive: snapshot.isLive
            ))
        }
        if !updated.isEmpty {
            store.followed = updated
            store.saveFollowed()
        }
        store.applyFollowedMetadata()
        store.requestCarPlayReload()
    }

    /// Best-effort recording / replay discovery limited to followed streamers.
    @MainActor
    static func refreshRecordings() async {
        let store = SharedStore.shared
        let rids = Set(store.followed.map { $0.rid }).union(store.favorites.map { $0.rid })
        var items: [RecordingItem] = []
        for rid in rids {
            guard let url = URL(string: "https://m.douyu.com/\(rid)/video"),
                  let (data, _) = try? await URLSession.shared.data(for: DouyuAuth.shared.makeRequest(url: url)),
                  let html = String(data: data, encoding: .utf8),
                  !html.contains("当前页面不存在") else { continue }
            items.append(contentsOf: parseRecordings(html: html, rid: rid))
        }
        store.recordings = items
        store.saveRecordings()
    }

    static func parseRecordings(html: String, rid: String) -> [RecordingItem] {
        // Parse embedded JSON objects that carry a video title and cover, if present.
        let pattern = "\"title\":\"([^\"]{2,80})\"[\\s\\S]{0,400}?\"(?:cover|pic|thumb)\":\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        return matches.prefix(6).map { match in
            let title = ns.substring(with: match.range(at: 1))
            let cover = ns.substring(with: match.range(at: 2))
                .replacingOccurrences(of: "\\/", with: "/")
            return RecordingItem(rid: rid, title: unescape(title), coverURL: cover, duration: "")
        }
    }

    // MARK: - Helpers

    private static func firstString(in text: String, key: String) -> String? {
        let pattern = "\"\(key)\":\"((?:\\\\.|[^\"\\\\])*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else {
            return nil
        }
        return (text as NSString).substring(with: match.range(at: 1))
    }

    private static func firstInt(in text: String, key: String) -> Int? {
        let pattern = "\"\(key)\":(\\d+)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else {
            return nil
        }
        return Int((text as NSString).substring(with: match.range(at: 1)))
    }

    private static func extractRIDs(from text: String) -> [String] {
        var rids: [String] = []
        // JSON form: "rid":1234567
        if let regex = try? NSRegularExpression(pattern: "\"rid\":(\\d{4,9})", options: []) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let rid = ns.substring(with: match.range(at: 1))
                if !rids.contains(rid) { rids.append(rid) }
            }
        }
        // H5 link form: m.douyu.com/1234567
        if rids.isEmpty, let regex = try? NSRegularExpression(pattern: "m\\.douyu\\.com/(\\d{4,9})", options: []) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let rid = ns.substring(with: match.range(at: 1))
                if !rids.contains(rid) { rids.append(rid) }
            }
        }
        return Array(rids.prefix(80))
    }

    private static func unescape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
            .replacingOccurrences(of: "\\n", with: "\n")
    }
}
