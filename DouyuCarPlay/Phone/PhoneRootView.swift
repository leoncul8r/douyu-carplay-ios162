import SwiftUI

struct PhoneRootView: View {
    @StateObject private var store = SharedStore.shared
    @State private var tab: PhoneTab = .favorites
    @State private var isLoggedIn = false
    @State private var showLogin = false
    @State private var showAddRoom = false
    @State private var clearLoginTrigger = UUID()
    @State private var favoritesEditing = false
    @State private var editingFavorite: FavoriteStreamer?
    @State private var editingDisplayName = ""
    @State private var toast: String?
    @State private var isRefreshing = false
    @State private var addedRID = ""

    private enum PhoneTab: String, CaseIterable {
        case favorites = "收藏"
        case follow = "关注"
        case settings = "设置"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusBar
                TabView(selection: $tab) {
                    favoritesPage
                        .tabItem { Label("收藏", systemImage: "star.fill") }
                        .tag(PhoneTab.favorites)
                    followPage
                        .tabItem { Label("关注", systemImage: "person.2") }
                        .tag(PhoneTab.follow)
                    settingsPage
                        .tabItem { Label("设置", systemImage: "gearshape") }
                        .tag(PhoneTab.settings)
                }
            }
            .navigationTitle("斗鱼CarPlay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isRefreshing)
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.footnote)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 72)
                        .transition(.opacity)
                }
            }
            .sheet(isPresented: $showLogin, onDismiss: {
                updateLoginState()
                refresh()
            }) {
                NavigationStack {
                    DouyuLoginWebView(clearSessionTrigger: clearLoginTrigger) {
                        updateLoginState()
                    }
                    .navigationTitle("登录斗鱼")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("完成") { showLogin = false }
                        }
                    }
                }
            }
            .sheet(isPresented: $showAddRoom) {
                addRoomSheet
            }
            .sheet(item: $editingFavorite) { fav in
                editFavoriteSheet(fav)
            }
            .task {
                updateLoginState()
                refresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dycDataChanged)) { _ in
                store.syncFromAppGroup()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dycConnectionChanged)) { _ in
                store.syncFromAppGroup()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dycPlaybackChanged)) { _ in
                store.syncFromAppGroup()
            }
        }
    }

    // MARK: - Status

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(store.carPlayConnected ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
            Text(store.carPlayConnected ? "车机已连接" : "等待连接 CarPlay")
                .font(.caption)
            Spacer()
            Text(isLoggedIn ? "已登录" : "未登录")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("收藏 \(store.favorites.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - Favorites Page

    private var favoritesPage: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    if isLoggedIn {
                        Text("账号已登录")
                            .foregroundStyle(.primary)
                    } else {
                        Button {
                            tab = .follow
                        } label: {
                            HStack {
                                Text("账号未登录")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("点击去登录")
                                    .font(.caption)
                                    .foregroundStyle(.blue)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("账号")
                }

                Section {
                    if store.favorites.isEmpty {
                        Text("暂无收藏，可在「关注」页点星标，或按房间号添加")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                            .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20))
                    } else {
                        ForEach(Array(store.favorites.enumerated()), id: \.element.rid) { index, fav in
                            favoriteRow(fav, index: index)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        store.removeFavorite(rid: fav.rid)
                                        showToast("已取消收藏")
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    Button {
                        showAddRoom = true
                    } label: {
                        Label("按房间号添加收藏", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 10, trailing: 16))
                } header: {
                    favoritesSectionHeader
                }
                .listRowBackground(Color(.systemGroupedBackground))
                .listRowSeparator(.hidden)
            }
            .listStyle(.insetGrouped)

            miniPlayerBar
        }
    }

    private var miniPlayerBar: some View {
        Group {
            if let command = store.activePlayback ?? store.pendingCommand {
                let isPlaying = store.activePlayback != nil
                Button {
                    store.cancelPlayback()
                    showToast("已取消车机播放")
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "tv.and.mediabox")
                            .font(.title3)
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(isPlaying ? "CarPlay 正在播放" : "CarPlay 即将播放")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.blue)
                            Text(command.displayName.isEmpty ? command.rid : command.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text("取消播放")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.blue.opacity(0.14))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Color.blue.opacity(0.5), lineWidth: 1)
                            )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 22)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.blue.opacity(0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(Color.blue.opacity(0.45), lineWidth: 1.5)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }
        }
    }

    private var favoritesSectionHeader: some View {
        HStack {
            Text("收藏直播间（仅开播的收藏主播显示在车机）")
            Spacer()
            if !store.favorites.isEmpty {
                Button(favoritesEditing ? "完成" : "编辑") {
                    withAnimation { favoritesEditing.toggle() }
                }
                .font(.subheadline)
            }
        }
    }

    private func favoriteRow(_ fav: FavoriteStreamer, index: Int) -> some View {
        let detail = [fav.category, fav.popularity.isEmpty ? "" : "\(fav.popularity)热度"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let isReplay = store.isReplay(fav.rid)
        let statusPrefix = isReplay ? "录播" : "在播"
        let statusText = fav.isLive ? (detail.isEmpty ? statusPrefix : "\(statusPrefix) · \(detail)") : "未开播"
        let statusColor = fav.isLive ? (isReplay ? Color.orange : Color.green) : Color.secondary
        let name = fav.displayName.isEmpty ? (fav.nickname.isEmpty ? fav.rid : fav.nickname) : fav.displayName

        let card = HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if favoritesEditing {
                HStack(spacing: 4) {
                    favoriteEditButton("pencil", disabled: false) {
                        openEditFavorite(fav)
                    }
                    favoriteEditButton("chevron.up", disabled: index == 0) {
                        store.moveFavorite(from: index, to: index - 1)
                    }
                    favoriteEditButton("chevron.down", disabled: index == store.favorites.count - 1) {
                        store.moveFavorite(from: index, to: index + 1)
                    }
                    favoriteEditButton("trash", role: .destructive, disabled: false) {
                        store.removeFavorite(rid: fav.rid)
                        if store.favorites.isEmpty { favoritesEditing = false }
                    }
                }
            } else {
                Text("点击进行\n车机播放")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.blue)
                    .multilineTextAlignment(.center)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())

        return AnyView(
            Group {
                if favoritesEditing {
                    card
                } else {
                    Button {
                        sendToCarPlay(rid: fav.rid, name: fav.displayName)
                    } label: {
                        card
                    }
                    .buttonStyle(.plain)
                }
            }
        )
    }

    private func favoriteEditButton(
        _ systemName: String,
        role: ButtonRole? = nil,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Image(systemName: systemName)
                .font(.caption.weight(.semibold))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.bordered)
        .disabled(disabled)
    }

    private func openEditFavorite(_ fav: FavoriteStreamer) {
        editingFavorite = fav
        editingDisplayName = fav.displayName
    }

    private func streamerRow(_ streamer: FollowedStreamer) -> some View {
        let isFav = store.isFavorite(streamer.rid)
        let isReplay = store.isReplay(streamer.rid)
        let detail = [streamer.category, streamer.popularity.isEmpty ? "" : "\(streamer.popularity)热度"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 10) {
            Button {
                sendToCarPlay(rid: streamer.rid, name: isFav ? favoriteName(for: streamer.rid) : streamer.nickname)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(streamer.nickname)
                                .font(.subheadline.weight(.medium))
                            if streamer.isLive {
                                Text(isReplay ? "轮播" : "在播")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background((isReplay ? Color.orange : Color.green).opacity(0.18), in: Capsule())
                                    .foregroundStyle(isReplay ? Color.orange : Color.green)
                            }
                        }
                        Text(streamer.isLive ? (detail.isEmpty ? (isReplay ? "轮播" : "在播") : detail) : "未开播")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                store.toggleFavorite(streamer)
                showToast(isFav ? "已取消收藏" : "已加入车机收藏")
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .foregroundStyle(isFav ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.borderless)
        }
    }

    // MARK: - Follow Page

    private var followPage: some View {
        let live = store.followed.filter { $0.isLive && !store.isReplay($0.rid) }
        let looping = store.followed.filter { $0.isLive && store.isReplay($0.rid) }
        let offline = store.followed.filter { !$0.isLive }

        return List {
            Section {
                if isLoggedIn {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("斗鱼账号已登录")
                            Text("关注列表与车机直播共用登录态")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("切换") {
                            clearLoginTrigger = UUID()
                            showLogin = true
                        }
                        .font(.caption)
                    }
                    Button("退出登录") {
                        Task {
                            await DouyuAuth.shared.clearSession()
                            store.followed = []
                            store.saveFollowed()
                            updateLoginState()
                            showToast("已退出登录，本地收藏保留")
                        }
                    }
                    .foregroundStyle(.red)
                    .font(.subheadline)
                } else {
                    Button {
                        showLogin = true
                    } label: {
                        Label("登录斗鱼账号，同步关注列表", systemImage: "person.crop.circle.badge.plus")
                    }
                }
            } header: {
                Text("账号")
            }

            if !live.isEmpty {
                Section {
                    ForEach(live) { streamer in
                        streamerRow(streamer)
                    }
                } header: {
                    Text("在播（\(live.count)）")
                }
            }

            if !looping.isEmpty {
                Section {
                    ForEach(looping) { streamer in
                        streamerRow(streamer)
                    }
                } header: {
                    Text("开播轮播（录播，\(looping.count)）")
                }
            }

            if !offline.isEmpty {
                Section {
                    ForEach(offline) { streamer in
                        streamerRow(streamer)
                    }
                } header: {
                    Text("未开播（\(offline.count)）")
                }
            }

            if store.followed.isEmpty {
                Section {
                    Text(isLoggedIn ? "暂无关注的主播，点右上角刷新" : "登录后可同步关注列表")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if !store.recordings.isEmpty {
                Section {
                    ForEach(store.recordings) { item in
                        Button {
                            sendToCarPlay(rid: item.rid, name: item.title)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.subheadline)
                                Text("房间 \(item.rid)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("主播视频")
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Settings Page

    private var settingsPage: some View {
        List {
            Section {
                Toggle("车机默认显示画面", isOn: Binding(
                    get: { store.showVideoByDefault },
                    set: { store.setShowVideoByDefault($0) }
                ))
            } header: {
                Text("播放偏好")
            } footer: {
                Text("默认关闭：车机点击收藏主播后先仅播放声音，需主动点「显示画面」。开启后车机进房直达画面，跳过仅音频。")
            }

            Section {
                HStack {
                    Text("CarPlay 连接")
                    Spacer()
                    Text(store.carPlayConnected ? "已连接" : "未连接")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("收藏同步数量")
                    Spacer()
                    Text("\(store.favorites.count)")
                        .foregroundStyle(.secondary)
                }
                if !store.lastSyncMessage.isEmpty {
                    Text(store.lastSyncMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("车机状态")
            }

            Section {
                Text("本 App 手机端不加载直播、不播放声音或画面，仅作配置与遥控；所有播放都在车机完成。行驶中观看画面存在安全与法律风险，建议仅在停车或后排使用。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("安全提示")
            } footer: {
                HStack(spacing: 4) {
                    Text("项目地址：")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Link("GitHub", destination: DYCConstants.repositoryURL)
                        .font(.caption2)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Sheets

    private var addRoomSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("输入斗鱼房间号", text: $addedRID)
                        .keyboardType(.numberPad)
                } footer: {
                    Text("添加后出现在车机收藏中，可在「收藏直播间」点「编辑」改名、排序或删除。")
                }
                Button("添加并刷新") {
                    let rid = addedRID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !rid.isEmpty else { return }
                    store.addFavoriteByRID(rid)
                    addedRID = ""
                    showAddRoom = false
                    refresh()
                    showToast("已添加收藏 \(rid)")
                }
                .disabled(addedRID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("按房间号添加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { showAddRoom = false }
                }
            }
        }
    }

    private func editFavoriteSheet(_ fav: FavoriteStreamer) -> some View {
        NavigationStack {
            Form {
                Section {
                    TextField("车机显示名称", text: $editingDisplayName)
                } header: {
                    Text("房间 \(fav.rid)")
                } footer: {
                    Text("仅用于车机列表显示，可改成好记的名字。")
                }
                if !fav.nickname.isEmpty {
                    Section {
                        Text(fav.nickname)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("主播昵称")
                    }
                }
            }
            .navigationTitle("编辑收藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { editingFavorite = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.updateFavoriteDisplayName(rid: fav.rid, name: editingDisplayName)
                        store.requestCarPlayReload()
                        editingFavorite = nil
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func updateLoginState() {
        isLoggedIn = DouyuAuth.shared.isLoggedIn()
    }

    private func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task { @MainActor in
            await DouyuAPI.refreshFollowed()
            await DouyuAPI.refreshRecordings()
            isRefreshing = false
            store.lastSyncMessage = "最近刷新：\(formattedTime(Date()))"
        }
    }

    private func sendToCarPlay(rid: String, name: String) {
        store.sendPlayCommand(rid: rid, displayName: name)
        showToast(store.carPlayConnected ? "已发送至车机" : "已记录指令，连接车机后生效")
    }

    private func favoriteName(for rid: String) -> String {
        store.favorites.first(where: { $0.rid == rid })?.displayName ?? ""
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation { toast = nil }
        }
    }

    private func formattedTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
