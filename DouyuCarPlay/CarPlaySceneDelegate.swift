import CarPlay
import UIKit

final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {

    private var window: CPWindow?
    private var interfaceController: CPInterfaceController?
    private var playbackContainer: CarPlayPlaybackContainer?
    private var observers: [NSObjectProtocol] = []
    private let store = SharedStore.shared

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
        let root = UIViewController()
        // Keep the overlay transparent and touch-transparent while idle so the
        // official CarPlay list template stays visible and interactive.
        root.view.backgroundColor = .clear
        root.view.isOpaque = false
        root.view.isUserInteractionEnabled = false
        window.rootViewController = root
        window.makeKeyAndVisible()
        window.isUserInteractionEnabled = true
        window.isMultipleTouchEnabled = true

        let container = CarPlayPlaybackContainer(frame: root.view.bounds)
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.isUserInteractionEnabled = true
        root.view.addSubview(container)
        playbackContainer = container
        container.onExitRequested = { [weak self] in
            self?.returnToList()
        }
        container.onVisibilityChanged = { [weak self] visible in
            self?.window?.rootViewController?.view.isUserInteractionEnabled = visible
        }

        // Edge-swipe back to the list in addition to the on-screen exit buttons.
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(returnToList))
        swipe.direction = .left
        container.addGestureRecognizer(swipe)

        store.setCarPlayConnected(true)
        registerObservers()
        reloadList()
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
            self?.returnToList()
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .dycReloadList, object: nil, queue: .main
        ) { [weak self] _ in
            self?.reloadList()
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .dycDataChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.store.syncFromAppGroup()
            self?.reloadList()
        })
    }

    private func unregisterObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    // MARK: - Templates

    private func reloadList() {
        guard let interfaceController else { return }
        store.syncFromAppGroup()
        let liveFavorites = store.favorites.filter { $0.isLive }
        let items: [CPListItem] = liveFavorites.map { fav in
            let detail = [fav.category, fav.popularity.isEmpty ? "" : "\(fav.popularity)热度"]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            let isReplay = store.isReplay(fav.rid)
            let status = isReplay ? "轮播中" : "直播中"
            let item = CPListItem(text: fav.displayName, detailText: detail.isEmpty ? status : "\(status) · \(detail)")
            item.handler = { [weak self] _, completion in
                self?.play(rid: fav.rid, displayName: fav.displayName)
                completion()
            }
            return item
        }
        let rows = items.isEmpty ? [emptyItem()] : items
        let template = CPListTemplate(
            title: "收藏在播 · \(liveFavorites.count) 个",
            sections: [CPListSection(items: rows)]
        )
        interfaceController.setRootTemplate(template, animated: false) { _, _ in }
    }

    private func emptyItem() -> CPListItem {
        let item = CPListItem(text: "暂无在播收藏", detailText: "手机端收藏的主播开播后会显示在这里")
        item.isEnabled = false
        return item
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
    }

    @objc private func returnToList() {
        playbackContainer?.stopPlayback()
        store.clearActivePlayback()
        reloadList()
    }
}
