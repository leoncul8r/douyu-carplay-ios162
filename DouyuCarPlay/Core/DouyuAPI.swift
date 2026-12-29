import Foundation

struct RoomSnapshot {
    let rid: String
    let nickname: String
    let roomName: String
    let category: String
    let popularity: String
    let coverURL: String
    let isLive: Bool
    let isReplay: Bool
}

/// Room status from the PC betard JSON. `videoLoop == 1` is the "轮播"
/// badge shown in Douyu's follow list, i.e. a looping replay rather than
/// a real live broadcast.
struct BetardInfo {
    let showStatus: Int
    let videoLoop: Int
    let nickname: String
    let roomName: String
    let category: String
    let coverURL: String

    var isLive: Bool { showStatus == 1 }
    var isReplay: Bool { showStatus == 1 && videoLoop == 1 }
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
            isLive: isLive,
            isReplay: false
        )
    }

    /// Lightweight PC room status JSON used to detect "轮播" (looping replay).
    static func fetchBetardInfo(rid: String) async -> BetardInfo? {
        guard let url = URL(string: "https://www.douyu.com/betard/\(rid)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.douyu.com/\(rid)", forHTTPHeaderField: "Referer")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let room = json["room"] as? [String: Any],
              room["show_status"] != nil || room["videoLoop"] != nil else {
            return nil
        }
        let showStatus = intValue(in: room, keys: ["show_status", "status"]) ?? 0
        let videoLoop = intValue(in: room, keys: ["videoLoop", "video_loop"]) ?? 0
        let cover = stringValue(in: room, keys: ["room_src", "rs1", "room_pic"])
        return BetardInfo(
            showStatus: showStatus,
            videoLoop: videoLoop,
            nickname: stringValue(in: room, keys: ["nickname", "owner_name"]),
            roomName: stringValue(in: room, keys: ["room_name"]),
            category: stringValue(in: room, keys: ["second_lvl_name", "cate2Name"]),
            coverURL: cover.hasPrefix("http") ? cover : ""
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

        // Betard status JSON tells us whether a "live" room is actually a 轮播 replay.
        let betardRIDs = Array(Set(discovered?.map { $0.rid } ?? []).union(rids).prefix(120))
        let betardInfos = await withTaskGroup(of: (String, BetardInfo)?.self) { group in
            for rid in betardRIDs {
                group.addTask {
                    guard let info = await fetchBetardInfo(rid: rid) else { return nil }
                    return (rid, info)
                }
            }
            var result: [String: BetardInfo] = [:]
            for await entry in group {
                if let (rid, info) = entry { result[rid] = info }
            }
            return result
        }

        var replayRIDs: Set<String> = []
        for (rid, info) in betardInfos where info.isReplay {
            replayRIDs.insert(rid)
        }
        if let discovered {
            for item in discovered where item.isReplay { replayRIDs.insert(item.rid) }
        }
        store.setReplayRIDs(replayRIDs)

        if let discovered {
            for index in store.followed.indices {
                let rid = store.followed[index].rid
                let item = store.followed[index]
                let betard = betardInfos[rid]
                let snap = snapshotMap[rid]
                if let betard {
                    store.followed[index].isLive = betard.isLive
                }
                if item.category.isEmpty {
                    if let betard, !betard.category.isEmpty { store.followed[index].category = betard.category }
                    else if let snap, !snap.category.isEmpty { store.followed[index].category = snap.category }
                }
                if item.popularity.isEmpty, let snap, !snap.popularity.isEmpty {
                    store.followed[index].popularity = snap.popularity
                }
                if item.nickname.isEmpty, let betard, !betard.nickname.isEmpty {
                    store.followed[index].nickname = betard.nickname
                }
                if item.roomName.isEmpty, let betard, !betard.roomName.isEmpty {
                    store.followed[index].roomName = betard.roomName
                }
            }
            store.saveFollowed()
        }

        for index in store.favorites.indices {
            let rid = store.favorites[index].rid
            let betard = betardInfos[rid]
            let snap = snapshotMap[rid]
            var fav = store.favorites[index]
            if let snap, !snap.nickname.isEmpty { fav.nickname = snap.nickname }
            if let betard, !betard.nickname.isEmpty { fav.nickname = betard.nickname }
            if let betard, !betard.roomName.isEmpty { fav.roomName = betard.roomName }
            else if let snap, !snap.roomName.isEmpty { fav.roomName = snap.roomName }
            if let betard, !betard.category.isEmpty { fav.category = betard.category }
            else if let snap, !snap.category.isEmpty { fav.category = snap.category }
            if let snap, !snap.popularity.isEmpty { fav.popularity = snap.popularity }
            if let betard, !betard.coverURL.isEmpty { fav.coverURL = betard.coverURL }
            else if let snap, !snap.coverURL.isEmpty { fav.coverURL = snap.coverURL }
            if let betard {
                fav.isLive = betard.isLive
            } else if let snap {
                fav.isLive = snap.isLive
            }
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
        let videoLoop = intValue(in: dict, keys: ["videoLoop", "video_loop"]) ?? 0
        return RoomSnapshot(
            rid: rid,
            nickname: unescape(nickname),
            roomName: unescape(roomName),
            category: unescape(category),
            popularity: unescape(popularity),
            coverURL: unescape(coverURL),
            isLive: isLive,
            isReplay: isLive && videoLoop == 1
        )
    }

    private static func intValue(in dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let value = dict[key] {
                if let number = value as? NSNumber { return number.intValue }
                if let string = value as? String { return Int(string) }
            }
        }
        return nil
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
