import UIKit
import WebKit

struct CarPlayListItem {
    let rid: String
    let title: String
    let detail: String
}

/// The single persistent content view mounted on the CarPlay window.
///
/// CarPlay never delivers touches to views inside CPWindow, so everything
/// drawn here is display-only: the idle list, the audio page and the video.
/// All interaction is driven by the CPMapTemplate controls owned by
/// CarPlaySceneDelegate (navigation bar buttons and map buttons).
final class CarPlayPlaybackContainer: UIView, WKNavigationDelegate, WKScriptMessageHandler {

    enum State {
        case idle
        case audioOnly
        case video
    }

    private(set) var state: State = .idle
    private var currentRID: String?
    private var currentDisplayName: String = ""
    private var listItems: [CarPlayListItem] = []
    private var selectedIndex: Int = 0

    /// Fired whenever the playback state changes so the scene can refresh
    /// the template buttons.
    var onStateChanged: (() -> Void)?

    private let webView: WKWebView

    // Idle list
    private let listView = UIView()
    private let listHeaderTitle = UILabel()
    private let listHeaderCount = UILabel()
    private let rowsStack = UIStackView()
    private let listHintLabel = UILabel()
    private let emptyStack = UIStackView()
    private let emptyIcon = UIImageView()
    private let emptyTitle = UILabel()
    private let emptySubtitle = UILabel()

    // Audio-only page
    private let audioCover = UIView()
    private let audioIcon = UIImageView()
    private let audioTitleLabel = UILabel()
    private let audioStatusLabel = UILabel()
    private let audioHintLabel = UILabel()

    override init(frame: CGRect) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let contentController = WKUserContentController()
        let js = """
        (function() {
          window.__dycShouldAutoPlay = true;
          var style = document.getElementById('dyc-video-visibility');
          if (!style) {
            style = document.createElement('style');
            style.id = 'dyc-video-visibility';
            style.textContent = 'html, body { width: 100vw !important; height: 100vh !important; margin: 0 !important; padding: 0 !important; overflow: hidden !important; background: #000 !important; }';
            (document.head || document.documentElement).appendChild(style);
          }
          function apply(hide) {
            var videos = document.querySelectorAll('video');
            for (var i = 0; i < videos.length; i++) {
              var v = videos[i];
              v.setAttribute('playsinline', '');
              v.setAttribute('webkit-playsinline', '');
              v.setAttribute('x5-playsinline', '');
              v.style.setProperty('position', 'fixed', 'important');
              v.style.setProperty('top', '0', 'important');
              if (hide) {
                // Keep the <video> alive and tiny instead of display:none,
                // so WKWebView continues outputting audio in audio-only mode.
                v.style.setProperty('left', '-9999px', 'important');
                v.style.setProperty('right', 'auto', 'important');
                v.style.setProperty('bottom', 'auto', 'important');
                v.style.setProperty('width', '1px', 'important');
                v.style.setProperty('height', '1px', 'important');
                v.style.setProperty('opacity', '0.01', 'important');
                v.style.setProperty('z-index', '0', 'important');
              } else {
                v.style.setProperty('left', '0', 'important');
                v.style.setProperty('right', '0', 'important');
                v.style.setProperty('bottom', '0', 'important');
                v.style.setProperty('width', '100vw', 'important');
                v.style.setProperty('height', '100vh', 'important');
                v.style.setProperty('min-width', '100vw', 'important');
                v.style.setProperty('min-height', '100vh', 'important');
                v.style.setProperty('opacity', '1', 'important');
                v.style.setProperty('object-fit', 'contain', 'important');
                v.style.setProperty('object-position', 'center center', 'important');
                v.style.setProperty('background', '#000', 'important');
                v.style.setProperty('z-index', '2147483647', 'important');
                if (v.paused) {
                  v.play().catch(function() {});
                }
              }
            }
            window.dispatchEvent(new Event('resize'));
          }
          window.dycSetVideoHidden = apply;
          apply(window.__dycVideoHidden === true);
          if (!window.__dycVideoObserverInstalled) {
            window.__dycVideoObserverInstalled = true;
            new MutationObserver(function(mutations) {
              var hasVideo = false;
              for (var i = 0; i < mutations.length && !hasVideo; i++) {
                var nodes = mutations[i].addedNodes;
                for (var j = 0; j < nodes.length; j++) {
                  var n = nodes[j];
                  if (n.tagName === 'VIDEO' || (n.querySelectorAll && n.querySelectorAll('video').length)) {
                    hasVideo = true;
                    break;
                  }
                }
              }
              if (hasVideo) apply(window.__dycVideoHidden === true);
            }).observe(document.documentElement, { childList: true, subtree: true });
          }
          window.webkit && window.webkit.messageHandlers.dycBridge &&
            window.webkit.messageHandlers.dycBridge.postMessage('domready');
        })();
        """
        contentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        config.userContentController = contentController

        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = DYCConstants.mobileUserAgent
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false

        super.init(frame: frame)
        contentController.add(self, name: "dycBridge")
        backgroundColor = .black
        clipsToBounds = true

        webView.navigationDelegate = self

        configureListView()
        configureAudioCover()

        addSubview(webView)
        addSubview(audioCover)
        addSubview(listView)

        webView.translatesAutoresizingMaskIntoConstraints = false
        audioCover.translatesAutoresizingMaskIntoConstraints = false
        listView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),

            audioCover.topAnchor.constraint(equalTo: topAnchor),
            audioCover.leadingAnchor.constraint(equalTo: leadingAnchor),
            audioCover.trailingAnchor.constraint(equalTo: trailingAnchor),
            audioCover.bottomAnchor.constraint(equalTo: bottomAnchor),

            listView.topAnchor.constraint(equalTo: topAnchor),
            listView.leadingAnchor.constraint(equalTo: leadingAnchor),
            listView.trailingAnchor.constraint(equalTo: trailingAnchor),
            listView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        applyState(.idle)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Subview setup

    private func configureListView() {
        listView.backgroundColor = UIColor(red: 0.055, green: 0.06, blue: 0.078, alpha: 1)
        listView.isHidden = true

        listHeaderTitle.text = "收藏在播"
        listHeaderTitle.textColor = .white
        listHeaderTitle.font = .systemFont(ofSize: 26, weight: .bold)
        listHeaderTitle.translatesAutoresizingMaskIntoConstraints = false

        listHeaderCount.textColor = UIColor.white.withAlphaComponent(0.6)
        listHeaderCount.font = .systemFont(ofSize: 15, weight: .medium)
        listHeaderCount.textAlignment = .right
        listHeaderCount.translatesAutoresizingMaskIntoConstraints = false

        rowsStack.axis = .vertical
        rowsStack.spacing = 10
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        listHintLabel.text = "用「上一条 / 下一条」切换，点右下角播放按钮进入车机播放"
        listHintLabel.textColor = UIColor.white.withAlphaComponent(0.45)
        listHintLabel.font = .systemFont(ofSize: 14, weight: .regular)
        listHintLabel.numberOfLines = 1
        listHintLabel.adjustsFontSizeToFitWidth = true
        listHintLabel.minimumScaleFactor = 0.8
        listHintLabel.translatesAutoresizingMaskIntoConstraints = false

        emptyIcon.image = UIImage(systemName: "tv")
        emptyIcon.tintColor = UIColor.white.withAlphaComponent(0.45)
        emptyIcon.contentMode = .scaleAspectFit
        emptyIcon.translatesAutoresizingMaskIntoConstraints = false

        emptyTitle.text = "暂无在播收藏"
        emptyTitle.textColor = .white
        emptyTitle.font = .systemFont(ofSize: 24, weight: .semibold)
        emptyTitle.textAlignment = .center

        emptySubtitle.text = "在手机端收藏的主播开播后会显示在这里"
        emptySubtitle.textColor = UIColor.white.withAlphaComponent(0.55)
        emptySubtitle.font = .systemFont(ofSize: 16, weight: .regular)
        emptySubtitle.textAlignment = .center
        emptySubtitle.numberOfLines = 0

        emptyStack.axis = .vertical
        emptyStack.alignment = .center
        emptyStack.spacing = 10
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyStack.addArrangedSubview(emptyIcon)
        emptyStack.addArrangedSubview(emptyTitle)
        emptyStack.addArrangedSubview(emptySubtitle)
        emptyStack.setCustomSpacing(18, after: emptyIcon)

        listView.addSubview(listHeaderTitle)
        listView.addSubview(listHeaderCount)
        listView.addSubview(rowsStack)
        listView.addSubview(listHintLabel)
        listView.addSubview(emptyStack)

        NSLayoutConstraint.activate([
            listHeaderTitle.topAnchor.constraint(equalTo: listView.safeAreaLayoutGuide.topAnchor, constant: 56),
            listHeaderTitle.leadingAnchor.constraint(equalTo: listView.leadingAnchor, constant: 28),

            listHeaderCount.centerYAnchor.constraint(equalTo: listHeaderTitle.centerYAnchor),
            listHeaderCount.trailingAnchor.constraint(equalTo: listView.trailingAnchor, constant: -28),
            listHeaderCount.leadingAnchor.constraint(greaterThanOrEqualTo: listHeaderTitle.trailingAnchor, constant: 12),

            rowsStack.topAnchor.constraint(equalTo: listHeaderTitle.bottomAnchor, constant: 16),
            rowsStack.leadingAnchor.constraint(equalTo: listView.leadingAnchor, constant: 24),
            rowsStack.trailingAnchor.constraint(equalTo: listView.trailingAnchor, constant: -24),

            listHintLabel.leadingAnchor.constraint(equalTo: listView.leadingAnchor, constant: 28),
            listHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: listView.trailingAnchor, constant: -132),
            listHintLabel.bottomAnchor.constraint(equalTo: listView.safeAreaLayoutGuide.bottomAnchor, constant: -16),

            emptyIcon.widthAnchor.constraint(equalToConstant: 64),
            emptyIcon.heightAnchor.constraint(equalToConstant: 64),
            emptyStack.centerXAnchor.constraint(equalTo: listView.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: listView.centerYAnchor, constant: 8),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: listView.leadingAnchor, constant: 32),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: listView.trailingAnchor, constant: -32)
        ])
    }

    private func configureAudioCover() {
        audioCover.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.095, alpha: 1)
        audioCover.isHidden = true

        audioIcon.image = UIImage(systemName: "waveform.circle.fill")
        audioIcon.tintColor = UIColor.white.withAlphaComponent(0.85)
        audioIcon.contentMode = .scaleAspectFit
        audioIcon.translatesAutoresizingMaskIntoConstraints = false

        audioTitleLabel.textColor = .white
        audioTitleLabel.font = .systemFont(ofSize: 32, weight: .bold)
        audioTitleLabel.textAlignment = .center
        audioTitleLabel.numberOfLines = 2

        audioStatusLabel.text = "仅音频播放中"
        audioStatusLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        audioStatusLabel.font = .systemFont(ofSize: 19, weight: .medium)
        audioStatusLabel.textAlignment = .center

        audioHintLabel.text = "点右上角「显示画面」查看直播画面\n点左上角「退出播放」返回收藏列表"
        audioHintLabel.textColor = UIColor.white.withAlphaComponent(0.5)
        audioHintLabel.font = .systemFont(ofSize: 15, weight: .regular)
        audioHintLabel.textAlignment = .center
        audioHintLabel.numberOfLines = 2

        let stack = UIStackView(arrangedSubviews: [audioIcon, audioTitleLabel, audioStatusLabel, audioHintLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.setCustomSpacing(18, after: audioIcon)
        stack.setCustomSpacing(26, after: audioStatusLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        audioCover.addSubview(stack)

        NSLayoutConstraint.activate([
            audioIcon.widthAnchor.constraint(equalToConstant: 72),
            audioIcon.heightAnchor.constraint(equalToConstant: 72),
            stack.centerXAnchor.constraint(equalTo: audioCover.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: audioCover.centerYAnchor, constant: 6),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: audioCover.leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: audioCover.trailingAnchor, constant: -40)
        ])
    }

    // MARK: - Public API

    var isPlaying: Bool { state != .idle }

    var isVideoVisible: Bool { state == .video }

    func updateList(items: [CarPlayListItem], selectedIndex: Int) {
        self.listItems = items
        self.selectedIndex = selectedIndex
        if state == .idle {
            renderList()
        }
    }

    func play(rid: String, displayName: String, showVideoImmediately: Bool) {
        currentRID = rid
        currentDisplayName = displayName
        audioTitleLabel.text = displayName
        audioStatusLabel.text = "正在加载直播音频…"

        Task { @MainActor in
            await DouyuAuth.shared.restoreCookies(to: webView)
            let request = DouyuAuth.shared.makeRequest(url: DYCConstants.roomURL(rid))
            webView.load(request)
            applyState(showVideoImmediately ? .video : .audioOnly)
        }
    }

    func setVideoVisible(_ visible: Bool) {
        guard state != .idle else { return }
        applyState(visible ? .video : .audioOnly)
    }

    /// Pause playback and return to the idle list.
    func stopPlayback() {
        guard state != .idle else { return }
        currentRID = nil
        applyVideoHidden(true)
        webView.evaluateJavaScript("document.querySelectorAll('video').forEach(function(v){ v.pause(); });")
        webView.load(URLRequest(url: URL(string: "about:blank")!))
        applyState(.idle)
    }

    // MARK: - State

    private func applyState(_ newState: State) {
        let old = state
        state = newState
        switch newState {
        case .idle:
            audioCover.isHidden = true
            listView.isHidden = false
            renderList()
        case .audioOnly:
            listView.isHidden = true
            audioCover.isHidden = false
            applyVideoHidden(true)
        case .video:
            listView.isHidden = true
            audioCover.isHidden = true
            applyVideoHidden(false)
            scheduleVideoRefresh()
        }
        if old != newState {
            onStateChanged?()
        }
    }

    /// Douyu's mobile player mounts its <video> asynchronously; re-apply the
    /// fullscreen layout a few times after switching so the picture appears
    /// even when the element is created late.
    private func scheduleVideoRefresh() {
        for delay in [0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.state == .video else { return }
                self.applyVideoHidden(false)
            }
        }
    }

    private func applyVideoHidden(_ hidden: Bool) {
        let flag = hidden ? "true" : "false"
        let js = "window.__dycVideoHidden = \(flag); if (window.dycSetVideoHidden) window.dycSetVideoHidden(\(flag));"
        webView.evaluateJavaScript(js)
    }

    // MARK: - Idle list rendering

    private func renderList() {
        listHeaderCount.text = "第 \(selectedIndex + 1) / \(listItems.count) 个在播"

        rowsStack.arrangedSubviews.forEach { view in
            rowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let isEmpty = listItems.isEmpty
        rowsStack.isHidden = isEmpty
        emptyStack.isHidden = !isEmpty
        listHintLabel.isHidden = isEmpty

        guard !isEmpty else { return }

        let maxVisible = 3
        var start = max(0, selectedIndex - maxVisible / 2)
        if start + maxVisible > listItems.count {
            start = max(0, listItems.count - maxVisible)
        }
        let end = min(listItems.count, start + maxVisible)
        for index in start..<end {
            rowsStack.addArrangedSubview(makeRow(item: listItems[index], index: index, selected: index == selectedIndex))
        }
    }

    private func makeRow(item: CarPlayListItem, index: Int, selected: Bool) -> UIView {
        let row = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.layer.cornerRadius = 14
        row.layer.cornerCurve = .continuous
        if selected {
            row.backgroundColor = UIColor.white.withAlphaComponent(0.94)
        } else {
            row.backgroundColor = UIColor.white.withAlphaComponent(0.09)
        }

        let icon = UIImageView(image: UIImage(systemName: selected ? "play.circle.fill" : "play.circle"))
        icon.contentMode = .scaleAspectFit
        icon.tintColor = selected ? .black : UIColor.white.withAlphaComponent(0.55)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = item.title
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        title.textColor = selected ? .black : .white
        title.lineBreakMode = .byTruncatingTail

        let detail = UILabel()
        detail.text = item.detail
        detail.font = .systemFont(ofSize: 14, weight: .regular)
        detail.textColor = selected ? UIColor.black.withAlphaComponent(0.62) : UIColor.white.withAlphaComponent(0.55)
        detail.lineBreakMode = .byTruncatingTail

        let textStack = UIStackView(arrangedSubviews: [title, detail])
        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(icon)
        row.addSubview(textStack)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 68),
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 18),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 28),
            icon.heightAnchor.constraint(equalToConstant: 28),
            textStack.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 14),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -18),
            textStack.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        return row
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if state == .audioOnly {
            audioStatusLabel.text = "仅音频播放中"
        }
        applyVideoHidden(state != .video)
        if state == .video {
            scheduleVideoRefresh()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if state == .audioOnly {
            audioStatusLabel.text = "加载失败，请退出后重试"
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if state == .audioOnly {
            audioStatusLabel.text = "加载失败，请退出后重试"
        }
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "dycBridge", state != .idle else { return }
        applyVideoHidden(state != .video)
    }
}
