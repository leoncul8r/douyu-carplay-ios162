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

/// Reads Douyu data from the logged-in mobile H5 endpoints and room pages.
/// Douyu has no public API, so every endpoint here is best-effort parsing of
/// authenticated H5 JSON / embedded SSR room data.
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

    /// Fetches the real followed-room list used by m.douyu.com/follow.
    /// Returns nil only when the request fails or is not authenticated;
    /// an empty array means the account genuinely follows nobody.
    static func fetchFollowedRooms() async -> [RoomSnapshot]? {
        var lastError = false

        // Primary: mobile H5 "我的关注" endpoint, paginated with offset/limit.
        let limit = 20
        var offset = 0
        var primary: [RoomSnapshot] = []
        for _ in 0..<10 {
            let urlString = "https://m.douyu.com/hgapi/livenc/follow/queryFollowRoomList?offset=\(offset)&limit=\(limit)"
            guard let url = URL(string: urlString) else { break }
            var request = DouyuAuth.shared.makeRequest(url: url)
            request.setValue("https://m.douyu.com/follow", forHTTPHeaderField: "Referer")
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let text = String(data: data, encoding: .utf8),
                  !text.contains("请提供token"), !text.contains("未登录"),
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                lastError = true
                break
            }
            guard apiSucceeded(json) else {
                lastError = true
                break
            }
            let batch = extractRoomObjects(from: json).compactMap { snapshot(from: $0) }
            if batch.isEmpty { break }
            for item in batch where !primary.contains(where: { $0.rid == item.rid }) {
                primary.append(item)
            }
            if batch.count < limit { break }
            offset += limit
        }
        if !lastError { return primary }

        // Fallbacks: PC web follow endpoints (different JSON shapes, same login cookies).
        let fallbacks = [
            ("https://www.douyu.com/wgapi/livenc/liveweb/follow/list", "https://www.douyu.com/"),
            ("https://www.douyu.com/wgapi/livenc/liveweb/follow/top3", "https://www.douyu.com/")
        ]
        for (urlString, referer) in fallbacks {
            guard let url = URL(string: urlString) else { continue }
            var request = DouyuAuth.shared.makeRequest(url: url)
            request.setValue(referer, forHTTPHeaderField: "Referer")
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data),
                  apiSucceeded(json) else { continue }
            let rooms = extractRoomObjects(from: json).compactMap { snapshot(from: $0) }
            if !rooms.isEmpty { return rooms }
        }
        return nil
    }

    /// Refreshes followed streamers from the authenticated follow list and
    /// updates live status / metadata of local favorites.
    @MainActor
    static func refreshFollowed() async {
        let store = SharedStore.shared
        let discovered = await fetchFollowedRooms()

        if let discovered {
            var merged: [FollowedStreamer] = []
            for item in discovered.sorted(by: { $0.rid < $1.rid }) {
                let existing = store.followed.first(where: { $0.rid == item.rid })
                merged.append(FollowedStreamer(
                    rid: item.rid,
                    nickname: item.nickname.isEmpty ? (existing?.nickname ?? item.rid) : item.nickname,
                    roomName: item.roomName,
                    category: item.category,
                    popularity: item.popularity,
                    coverURL: item.coverURL,
                    avatarURL: existing?.avatarURL ?? "",
                    isLive: item.isLive
                ))
            }
            store.followed = merged
            store.saveFollowed()
        }

        // Fetch room details for favorites (and cached follows when the list API failed),
        // so manually added rooms such as 6657 still show live state and category.
        let rids = Set(store.favorites.map { $0.rid })
            .union(discovered == nil ? store.followed.map { $0.rid } : [])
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
        let snapshotMap = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.rid, $0) })

        if let discovered {
            // Enrich followed items that had no category/popularity in the follow API.
            for index in store.followed.indices {
                guard let snap = snapshotMap[store.followed[index].rid] else { continue }
                let item = store.followed[index]
                if item.category.isEmpty && !snap.category.isEmpty { store.followed[index].category = snap.category }
                if item.popularity.isEmpty && !snap.popularity.isEmpty { store.followed[index].popularity = snap.popularity }
            }
            store.saveFollowed()
        }

        for index in store.favorites.indices {
            guard let snap = snapshotMap[store.favorites[index].rid] else { continue }
            var fav = store.favorites[index]
            if !snap.nickname.isEmpty { fav.nickname = snap.nickname }
            if !snap.roomName.isEmpty { fav.roomName = snap.roomName }
            if !snap.category.isEmpty { fav.category = snap.category }
            if !snap.popularity.isEmpty { fav.popularity = snap.popularity }
            if !snap.coverURL.isEmpty { fav.coverURL = snap.coverURL }
            fav.isLive = snap.isLive
            store.favorites[index] = fav
        }
        store.applyFollowedMetadata()
        store.saveFavorites()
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

    private static func apiSucceeded(_ json: Any) -> Bool {
        guard let dict = json as? [String: Any] else { return false }
        if let failed = codeFailed(in: dict) { return !failed }
        if let nested = dict["data"] as? [String: Any], let failed = codeFailed(in: nested) {
            return !failed
        }
        return true
    }

    private static func codeFailed(in dict: [String: Any]) -> Bool? {
        guard let code = dict["error"] ?? dict["code"] else { return nil }
        if let number = code as? NSNumber { return number.intValue != 0 }
        if let string = code as? String { return string != "0" }
        return false
    }

    private static func extractRoomObjects(from json: Any) -> [[String: Any]] {
        var results: [[String: Any]] = []
        var seen: Set<String> = []
        func walk(_ value: Any) {
            if let dict = value as? [String: Any] {
                let rid = stringValue(in: dict, keys: ["room_id", "rid", "roomId"])
                let hasRoomFields = dict["nickname"] != nil || dict["nn"] != nil ||
                    dict["room_name"] != nil || dict["rn"] != nil ||
                    dict["showStatus"] != nil || dict["show_status"] != nil ||
                    dict["isLive"] != nil
                if !rid.isEmpty && hasRoomFields {
                    if !seen.contains(rid) {
                        seen.insert(rid)
                        results.append(dict)
                    }
                    return
                }
                for nested in dict.values { walk(nested) }
            } else if let array = value as? [Any] {
                for nested in array { walk(nested) }
            }
        }
        walk(json)
        return results
    }

    private static func snapshot(from dict: [String: Any]) -> RoomSnapshot? {
        let rid = stringValue(in: dict, keys: ["room_id", "rid", "roomId"])
        guard !rid.isEmpty else { return nil }
        let nickname = stringValue(in: dict, keys: ["nickname", "nn", "owner_name", "anchorName"])
        let roomName = stringValue(in: dict, keys: ["room_name", "rn", "roomName", "title"])
        let category = stringValue(in: dict, keys: ["cate2Name", "cate_name", "categoryName", "category"])
        let popularity = stringValue(in: dict, keys: ["hn", "ol", "popularity", "hot"])
        let coverURL = stringValue(in: dict, keys: ["room_src", "rs16", "rs1", "roomSrc", "cover", "coverURL"])
            .replacingOccurrences(of: "\\/", with: "/")
        let liveValue = dict["showStatus"] ?? dict["show_status"] ?? dict["isLive"] ?? dict["live_status"]
        let isLive: Bool
        if let number = liveValue as? NSNumber {
            isLive = number.intValue == 1
        } else if let string = liveValue as? String {
            isLive = string == "1"
        } else {
            isLive = false
        }
        guard !nickname.isEmpty || !roomName.isEmpty || isLive else { return nil }
        return RoomSnapshot(
            rid: rid,
            nickname: unescape(nickname),
            roomName: unescape(roomName),
            category: unescape(category),
            popularity: unescape(popularity),
            coverURL: unescape(coverURL),
            isLive: isLive
        )
    }

    private static func stringValue(in dict: [String: Any], keys: [String]) -> String {
        for key in keys {
            if let value = dict[key] {
                if let string = value as? String { return string }
                if let number = value as? NSNumber { return number.stringValue }
            }
        }
        return ""
    }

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

    private static func unescape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
            .replacingOccurrences(of: "\\n", with: "\n")
    }
}
