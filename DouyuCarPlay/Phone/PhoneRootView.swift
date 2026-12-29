import SwiftUI

struct PhoneRootView: View {
    @StateObject private var store = SharedStore.shared
    @State private var tab: PhoneTab = .follow
    @State private var contentTab: ContentTab = .live
    @State private var isLoggedIn = false
    @State private var showLogin = false
    @State private var showAddRoom = false
    @State private var clearLoginTrigger = UUID()
    @State private var toast: String?
    @State private var isRefreshing = false
    @State private var addedRID = ""

    private enum PhoneTab: String, CaseIterable {
        case follow = "关注"
        case content = "直播"
        case settings = "设置"
    }

    private enum ContentTab: String, CaseIterable {
        case live = "在播"
        case replay = "录播"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusBar
                TabView(selection: $tab) {
                    followPage.tag(PhoneTab.follow)
                    contentPage.tag(PhoneTab.content)
                    settingsPage.tag(PhoneTab.settings)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .navigationTitle("斗鱼车机")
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
                        .padding(.bottom, 24)
                        .transition(.opacity)
                }
            }
            .sheet(isPresented: $showLogin, onDismiss: { updateLoginState() }) {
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

    private var bottomTabs: some View {
        HStack {
            ForEach(PhoneTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: icon(for: item))
                        Text(item.rawValue).font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(tab == item ? Color.accentColor : Color.secondary)
                }
            }
        }
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func icon(for tab: PhoneTab) -> String {
        switch tab {
        case .follow: return "person.2"
        case .content: return "play.square"
        case .settings: return "gearshape"
        }
    }

    // MARK: - Follow Page

    private var followPage: some View {
        VStack(spacing: 0) {
            List {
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

                Section {
                    if store.favorites.isEmpty {
                        Text("暂无收藏，点主播右侧星标添加")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.favorites) { fav in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(fav.displayName.isEmpty ? (fav.nickname.isEmpty ? fav.rid : fav.nickname) : fav.displayName)
                                        .font(.headline)
                                    Text(fav.isLive ? "在播 · \(fav.category)" : "未开播")
                                        .font(.caption)
                                        .foregroundStyle(fav.isLive ? Color.green : Color.secondary)
                                }
                                Spacer()
                                Button {
                                    sendToCarPlay(rid: fav.rid, name: fav.displayName)
                                } label: {
                                    Text("发送至车机")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(!store.carPlayConnected)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    if let index = store.favorites.firstIndex(where: { $0.rid == fav.rid }) {
                                        store.favorites.remove(at: index)
                                        store.saveFavorites()
                                    }
                                } label: {
                                    Label("取消收藏", systemImage: "star.slash")
                                }
                            }
                        }
                    }
                    Button {
                        showAddRoom = true
                    } label: {
                        Label("按房间号添加收藏", systemImage: "plus.circle")
                    }
                } header: {
                    Text("车机收藏（仅开播的收藏主播显示在车机）")
                }

                if !store.followed.isEmpty {
                    Section {
                        ForEach(store.followed) { streamer in
                            streamerRow(streamer)
                        }
                    } header: {
                        Text("我的关注（\(store.followed.count)）")
                    }
                }
            }
            .listStyle(.insetGrouped)
            bottomTabs
        }
    }

    private func streamerRow(_ streamer: FollowedStreamer) -> some View {
        let isFav = store.isFavorite(streamer.rid)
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
                                Text("在播")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.green.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                        }
                        Text(streamer.isLive ? "\(streamer.category) · \(streamer.popularity)" : "未开播")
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

    // MARK: - Content Page

    private var contentPage: some View {
        VStack(spacing: 0) {
            Picker("", selection: $contentTab) {
                ForEach(ContentTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            List {
                switch contentTab {
                case .live:
                    let live = store.followed.filter { $0.isLive }
                    if live.isEmpty {
                        Text("关注的主播暂无在播")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(live) { streamer in
                            streamerRow(streamer)
                        }
                    }
                case .replay:
                    if store.recordings.isEmpty {
                        Text("暂无已关注主播的录播")
                            .foregroundStyle(.secondary)
                    } else {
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
                    }
                }
            }
            .listStyle(.insetGrouped)
            bottomTabs
        }
    }

    // MARK: - Settings Page

    private var settingsPage: some View {
        VStack(spacing: 0) {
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
                }
            }
            .listStyle(.insetGrouped)
            bottomTabs
        }
    }

    private var addRoomSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("输入斗鱼房间号，例如 6979222", text: $addedRID)
                        .keyboardType(.numberPad)
                } footer: {
                    Text("添加后立即出现在车机收藏中，可长按/左滑改显示名或取消收藏。")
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
