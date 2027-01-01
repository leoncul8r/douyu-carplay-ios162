import CarPlay
import UIKit

final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {

    private var window: CPWindow?
    private var interfaceController: CPInterfaceController?
    private var playbackContainer: CarPlayPlaybackContainer?
    private var mapTemplate: CPMapTemplate?
    private var observers: [NSObjectProtocol] = []
    private let store = SharedStore.shared

    private var listItems: [CarPlayListItem] = []
    private var selectedIndex: Int = 0

    // MARK: - CarPlay scene lifecycle

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController,
        to window: CPWindow
    ) {
        self.interfaceController = interfaceController
        self.window = window

        window.windowLevel = .normal
        window.backgroundColor = .black
        window.isOpaque = true

        let root = UIViewController()
        root.view.backgroundColor = .black
        root.view.isOpaque = true
        window.rootViewController = root
        window.makeKeyAndVisible()
        window.isUserInteractionEnabled = true
        window.isMultipleTouchEnabled = true

        // CPWindow content is display-only on CarPlay; every action is driven
        // by the CPMapTemplate controls configured below.
        let container = CarPlayPlaybackContainer(frame: root.view.bounds)
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.isUserInteractionEnabled = false
        root.view.addSubview(container)
        playbackContainer = container
        container.onStateChanged = { [weak self] in
            self?.updateTemplate()
        }

        store.setCarPlayConnected(true)
        registerObservers()
        installMapTemplate()
        refreshList()
        if let pending = store.consumePendingCommand() {
            play(rid: pending.rid, displayName: pending.displayName)
        }
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController,
        from window: CPWindow
    ) {
        unregisterObservers()
        playbackContainer?.stopPlayback()
        playbackContainer = nil
        mapTemplate = nil
        self.interfaceController = nil
        self.window = nil
        store.clearActivePlayback()
        store.setCarPlayConnected(false)
    }

    // MARK: - Observers

    private func registerObservers() {
        unregisterObservers()
        observers.append(NotificationCenter.default.addObserver(
            forName: .dycPlayCommand, object: nil, queue: .main
        ) { [weak self] notification in
            guard let command = notification.object as? PlayCommand else { return }
            self?.play(rid: command.rid, displayName: command.displayName)
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .dycStopPlayback, object: nil, queue: .main
        ) { [weak self] _ in
            self?.stopPlayback()
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .dycReloadList, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshList()
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .dycDataChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshList()
        })
    }

    private func unregisterObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    // MARK: - Template

    /// A CPMapTemplate is the only root template that lets the app draw its
    /// own content in CPWindow, and its navigation bar / map buttons are the
    /// only controls that receive touches on the car screen.
    private func installMapTemplate() {
        guard let interfaceController else { return }
        let template = CPMapTemplate()
        template.automaticallyHidesNavigationBar = false
        template.hidesButtonsWithNavigationBar = false
        mapTemplate = template
        interfaceController.setRootTemplate(template, animated: false) { _, _ in }
    }

    private func updateTemplate() {
        guard let template = mapTemplate else { return }
        let state = playbackContainer?.state ?? .idle

        switch state {
        case .idle:
            let hasItems = !listItems.isEmpty
            let previous = CPBarButton(title: "上一条") { [weak self] _ in
                self?.moveSelection(-1)
            }
            previous.isEnabled = listItems.count > 1
            let next = CPBarButton(title: "下一条") { [weak self] _ in
                self?.moveSelection(1)
            }
            next.isEnabled = listItems.count > 1
            template.leadingNavigationBarButtons = [previous]
            template.trailingNavigationBarButtons = [next]

            if hasItems {
                let playButton = CPMapButton { [weak self] _ in
                    self?.playSelected()
                }
                playButton.image = UIImage(systemName: "play.circle.fill")
                template.mapButtons = [playButton]
            } else {
                template.mapButtons = []
            }

        case .audioOnly, .video:
            let exitButton = CPBarButton(title: "退出播放") { [weak self] _ in
                self?.stopPlayback()
            }
            let toggleButton = CPBarButton(title: state == .video ? "隐藏画面" : "显示画面") { [weak self] _ in
                self?.toggleVideo()
            }
            template.leadingNavigationBarButtons = [exitButton]
            template.trailingNavigationBarButtons = [toggleButton]

            let toggleMapButton = CPMapButton { [weak self] _ in
                self?.toggleVideo()
            }
            toggleMapButton.image = UIImage(systemName: state == .video ? "eye.slash.fill" : "eye.fill")
            let exitMapButton = CPMapButton { [weak self] _ in
                self?.stopPlayback()
            }
            exitMapButton.image = UIImage(systemName: "xmark.circle.fill")
            template.mapButtons = [toggleMapButton, exitMapButton]
        }
    }

    // MARK: - List

    private func refreshList() {
        store.syncFromAppGroup()
        let liveFavorites = store.favorites.filter { $0.isLive }
        listItems = liveFavorites.map { fav in
            let detail = [fav.category, fav.popularity.isEmpty ? "" : "\(fav.popularity)热度"]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            let status = store.isReplay(fav.rid) ? "轮播中" : "直播中"
            return CarPlayListItem(
                rid: fav.rid,
                title: fav.displayName,
                detail: detail.isEmpty ? status : "\(status) · \(detail)"
            )
        }
        if selectedIndex >= listItems.count {
            selectedIndex = max(0, listItems.count - 1)
        }
        selectedIndex = max(0, selectedIndex)
        playbackContainer?.updateList(items: listItems, selectedIndex: selectedIndex)
        updateTemplate()
    }

    private func moveSelection(_ delta: Int) {
        guard !listItems.isEmpty else { return }
        let count = listItems.count
        selectedIndex = ((selectedIndex + delta) % count + count) % count
        playbackContainer?.updateList(items: listItems, selectedIndex: selectedIndex)
    }

    private func playSelected() {
        guard listItems.indices.contains(selectedIndex) else { return }
        let item = listItems[selectedIndex]
        play(rid: item.rid, displayName: item.title)
    }

    // MARK: - Playback

    private func play(rid: String, displayName: String) {
        let name = displayName.isEmpty ? rid : displayName
        store.markPlaybackStarted(PlayCommand(rid: rid, displayName: name, nonce: UUID()))
        playbackContainer?.play(
            rid: rid,
            displayName: name,
            showVideoImmediately: store.showVideoByDefault
        )
        updateTemplate()
    }

    private func toggleVideo() {
        guard let container = playbackContainer else { return }
        switch container.state {
        case .idle:
            return
        case .audioOnly:
            container.setVideoVisible(true)
        case .video:
            container.setVideoVisible(false)
        }
        updateTemplate()
    }

    private func stopPlayback() {
        playbackContainer?.stopPlayback()
        store.clearActivePlayback()
        refreshList()
    }
}
