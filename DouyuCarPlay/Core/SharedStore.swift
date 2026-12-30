import Foundation
import Combine

struct FollowedStreamer: Codable, Identifiable, Equatable {
    var id: String { rid }
    let rid: String
    var nickname: String
    var roomName: String
    var category: String
    var popularity: String
    var coverURL: String
    var avatarURL: String
    var isLive: Bool
}

struct FavoriteStreamer: Codable, Identifiable, Equatable {
    var id: String { rid }
    let rid: String
    var displayName: String
    var nickname: String
    var roomName: String
    var category: String
    var popularity: String
    var coverURL: String
    var isLive: Bool
    var addedAt: Date
}

struct RecordingItem: Codable, Identifiable, Equatable {
    var id: String { rid + "-" + title }
    let rid: String
    let title: String
    let coverURL: String
    let duration: String
}

struct PlayCommand: Codable, Equatable {
    let rid: String
    let displayName: String
    let nonce: UUID
}

extension Notification.Name {
    static let dycPlayCommand = Notification.Name("dyc.play.command")
    static let dycStopPlayback = Notification.Name("dyc.stop.playback")
    static let dycPlaybackChanged = Notification.Name("dyc.playback.changed")
    static let dycReloadList = Notification.Name("dyc.reload.list")
    static let dycConnectionChanged = Notification.Name("dyc.connection.changed")
    static let dycDataChanged = Notification.Name("dyc.data.changed")
}

/// Single source of truth shared between the phone remote UI and the CarPlay scene.
/// Both scenes run in the same process, so notifications deliver immediately;
/// App Group storage keeps values across launches and scene restarts.
final class SharedStore: ObservableObject {
    static let shared = SharedStore()

    private let defaults: UserDefaults
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    @Published var followed: [FollowedStreamer] = []
    @Published var favorites: [FavoriteStreamer] = []
    @Published var recordings: [RecordingItem] = []
    @Published var replayRIDs: Set<String> = []
    @Published var showVideoByDefault: Bool = false
    @Published var carPlayConnected: Bool = false
    @Published var pendingCommand: PlayCommand?
    @Published var activePlayback: PlayCommand?
    @Published var lastSyncMessage: String = ""

    private enum Key {
        static let followed = "dyc.followed"
        static let favorites = "dyc.favorites"
        static let recordings = "dyc.recordings"
        static let replayRIDs = "dyc.replayRIDs"
        static let showVideoByDefault = "dyc.showVideoByDefault"
        static let pendingCommand = "dyc.pendingCommand"
        static let activePlayback = "dyc.activePlayback"
        static let reloadNonce = "dyc.reloadNonce"
    }

    init() {
        defaults = UserDefaults(suiteName: DYCConstants.appGroupID) ?? .standard
        decoder.dateDecodingStrategy = .iso8601
        encoder.dateEncodingStrategy = .iso8601
        load()
        syncFromAppGroup()
    }

    func load() {
        if let data = defaults.data(forKey: Key.followed),
           let items = try? decoder.decode([FollowedStreamer].self, from: data) {
            followed = items
        }
        if let data = defaults.data(forKey: Key.favorites),
           let items = try? decoder.decode([FavoriteStreamer].self, from: data) {
            favorites = items
        }
        if let data = defaults.data(forKey: Key.recordings),
           let items = try? decoder.decode([RecordingItem].self, from: data) {
            recordings = items
        }
        if let rids = defaults.array(forKey: Key.replayRIDs) as? [String] {
            replayRIDs = Set(rids)
        }
        showVideoByDefault = defaults.bool(forKey: Key.showVideoByDefault)
        pendingCommand = decodeCommand(forKey: Key.pendingCommand)
        activePlayback = decodeCommand(forKey: Key.activePlayback)
    }

    private func decodeCommand(forKey key: String) -> PlayCommand? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? decoder.decode(PlayCommand.self, from: data)
    }

    func syncFromAppGroup() {
        if let data = defaults.data(forKey: Key.followed),
           let items = try? decoder.decode([FollowedStreamer].self, from: data) {
            followed = items
        }
        if let data = defaults.data(forKey: Key.favorites),
           let items = try? decoder.decode([FavoriteStreamer].self, from: data) {
            favorites = items
        }
        if let data = defaults.data(forKey: Key.recordings),
           let items = try? decoder.decode([RecordingItem].self, from: data) {
            recordings = items
        }
        if let rids = defaults.array(forKey: Key.replayRIDs) as? [String] {
            replayRIDs = Set(rids)
        }
        let newValue = defaults.bool(forKey: Key.showVideoByDefault)
        if newValue != showVideoByDefault {
            showVideoByDefault = newValue
        }
        let newPending = decodeCommand(forKey: Key.pendingCommand)
        if newPending != pendingCommand { pendingCommand = newPending }
        let newActive = decodeCommand(forKey: Key.activePlayback)
        if newActive != activePlayback { activePlayback = newActive }
    }

    func saveFollowed() {
        if let data = try? encoder.encode(followed) {
            defaults.set(data, forKey: Key.followed)
        }
        NotificationCenter.default.post(name: .dycDataChanged, object: nil)
    }

    func saveFavorites() {
        if let data = try? encoder.encode(favorites) {
            defaults.set(data, forKey: Key.favorites)
        }
        NotificationCenter.default.post(name: .dycDataChanged, object: nil)
    }

    func saveRecordings() {
        if let data = try? encoder.encode(recordings) {
            defaults.set(data, forKey: Key.recordings)
        }
        NotificationCenter.default.post(name: .dycDataChanged, object: nil)
    }

    func isReplay(_ rid: String) -> Bool {
        replayRIDs.contains(rid)
    }

    func setReplayRIDs(_ rids: Set<String>) {
        guard replayRIDs != rids else { return }
        replayRIDs = rids
        defaults.set(Array(rids).sorted(), forKey: Key.replayRIDs)
        NotificationCenter.default.post(name: .dycDataChanged, object: nil)
    }

    func setShowVideoByDefault(_ value: Bool) {
        showVideoByDefault = value
        defaults.set(value, forKey: Key.showVideoByDefault)
    }

    func isFavorite(_ rid: String) -> Bool {
        favorites.contains { $0.rid == rid }
    }

    func toggleFavorite(_ streamer: FollowedStreamer, displayName: String? = nil) {
        if let index = favorites.firstIndex(where: { $0.rid == streamer.rid }) {
            favorites.remove(at: index)
        } else {
            favorites.append(FavoriteStreamer(
                rid: streamer.rid,
                displayName: displayName ?? streamer.nickname,
                nickname: streamer.nickname,
                roomName: streamer.roomName,
                category: streamer.category,
                popularity: streamer.popularity,
                coverURL: streamer.coverURL,
                isLive: streamer.isLive,
                addedAt: Date()
            ))
        }
        saveFavorites()
    }

    func removeFavorite(rid: String) {
        favorites.removeAll { $0.rid == rid }
        saveFavorites()
        requestCarPlayReload()
    }

    func moveFavorite(from source: Int, to destination: Int) {
        guard favorites.indices.contains(source),
              destination >= 0, destination < favorites.count,
              source != destination else { return }
        let item = favorites.remove(at: source)
        favorites.insert(item, at: destination)
        saveFavorites()
        requestCarPlayReload()
    }

    func updateFavoriteDisplayName(rid: String, name: String) {
        guard let index = favorites.firstIndex(where: { $0.rid == rid }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        favorites[index].displayName = trimmed.isEmpty ? favorites[index].nickname : trimmed
        saveFavorites()
    }

    func addFavoriteByRID(_ rid: String, displayName: String? = nil) {
        let clean = rid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !isFavorite(clean) else { return }
        favorites.append(FavoriteStreamer(
            rid: clean,
            displayName: displayName ?? clean,
            nickname: "",
            roomName: "",
            category: "",
            popularity: "",
            coverURL: "",
            isLive: true,
            addedAt: Date()
        ))
        saveFavorites()
    }

    /// Merge live status / metadata from the followed list into favorites.
    func applyFollowedMetadata() {
        var changed = false
        for index in favorites.indices {
            guard let match = followed.first(where: { $0.rid == favorites[index].rid }) else { continue }
            let fav = favorites[index]
            let newNickname = match.nickname.isEmpty ? fav.nickname : match.nickname
            let newRoom = match.roomName.isEmpty ? fav.roomName : match.roomName
            let newCategory = match.category.isEmpty ? fav.category : match.category
            let newCover = match.coverURL.isEmpty ? fav.coverURL : match.coverURL
            if fav.nickname != newNickname || fav.roomName != newRoom ||
               fav.category != newCategory || fav.coverURL != newCover ||
               fav.popularity != match.popularity || fav.isLive != match.isLive {
                favorites[index].nickname = newNickname
                favorites[index].roomName = newRoom
                favorites[index].category = newCategory
                favorites[index].popularity = match.popularity
                favorites[index].coverURL = newCover
                favorites[index].isLive = match.isLive
                changed = true
            }
        }
        if changed { saveFavorites() }
    }

    func sendPlayCommand(rid: String, displayName: String) {
        let command = PlayCommand(rid: rid, displayName: displayName, nonce: UUID())
        pendingCommand = command
        if let data = try? encoder.encode(command) {
            defaults.set(data, forKey: Key.pendingCommand)
        }
        NotificationCenter.default.post(name: .dycPlaybackChanged, object: nil)
        NotificationCenter.default.post(name: .dycPlayCommand, object: command)
    }

    func consumePendingCommand() -> PlayCommand? {
        guard let command = decodeCommand(forKey: Key.pendingCommand) else { return nil }
        defaults.removeObject(forKey: Key.pendingCommand)
        if pendingCommand == command { pendingCommand = nil }
        NotificationCenter.default.post(name: .dycPlaybackChanged, object: nil)
        return command
    }

    func markPlaybackStarted(_ command: PlayCommand) {
        defaults.removeObject(forKey: Key.pendingCommand)
        pendingCommand = nil
        activePlayback = command
        if let data = try? encoder.encode(command) {
            defaults.set(data, forKey: Key.activePlayback)
        }
        NotificationCenter.default.post(name: .dycPlaybackChanged, object: nil)
    }

    func clearActivePlayback() {
        defaults.removeObject(forKey: Key.activePlayback)
        activePlayback = nil
        NotificationCenter.default.post(name: .dycPlaybackChanged, object: nil)
    }

    /// Cancel a queued command or stop the current CarPlay playback.
    func cancelPlayback() {
        defaults.removeObject(forKey: Key.pendingCommand)
        defaults.removeObject(forKey: Key.activePlayback)
        pendingCommand = nil
        activePlayback = nil
        NotificationCenter.default.post(name: .dycPlaybackChanged, object: nil)
        NotificationCenter.default.post(name: .dycStopPlayback, object: nil)
    }

    func requestCarPlayReload() {
        defaults.set(UUID().uuidString, forKey: Key.reloadNonce)
        NotificationCenter.default.post(name: .dycReloadList, object: nil)
    }

    func setCarPlayConnected(_ connected: Bool) {
        guard carPlayConnected != connected else { return }
        carPlayConnected = connected
        NotificationCenter.default.post(name: .dycConnectionChanged, object: connected)
    }
}
