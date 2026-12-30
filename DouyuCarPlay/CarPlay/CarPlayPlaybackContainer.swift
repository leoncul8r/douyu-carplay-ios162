import UIKit
import WebKit

/// The single persistent H5 playback container mounted on the CarPlay window.
/// It creates the only live WebView in the app: audio and video both come from
/// this one Douyu mobile player, with the video layer hidden or revealed via JS.
final class CarPlayPlaybackContainer: UIView, WKNavigationDelegate, WKScriptMessageHandler {

    private enum State {
        case idle
        case audioOnly
        case video
    }

    private var state: State = .idle
    private var currentRID: String?
    private var currentDisplayName: String = ""
    private let webView: WKWebView
    private let audioOverlay: UIView
    private let showVideoButton: UIButton
    private let audioStatusLabel: UILabel
    private let audioTitleLabel: UILabel
    private let hideVideoButton: UIButton
    private let exitVideoButton: UIButton
    private let exitAudioButton: UIButton

    /// Invoked when the user taps an exit button; the scene stops playback and shows the list.
    var onExitRequested: (() -> Void)?

    override init(frame: CGRect) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let contentController = WKUserContentController()
        let js = """
        (function() {
          function apply(hide) {
            var style = document.getElementById('dyc-video-visibility');
            if (!style) {
              style = document.createElement('style');
              style.id = 'dyc-video-visibility';
              document.head.appendChild(style);
            }
            // Keep the <video> element alive and tiny instead of display:none,
            // so iOS WKWebView continues outputting audio in audio-only mode.
            style.textContent = hide
              ? 'video { position: fixed !important; left: -9999px !important; top: 0 !important; width: 1px !important; height: 1px !important; opacity: 0.01 !important; } html, body { background: #000 !important; }'
              : '';
            var videos = document.querySelectorAll('video');
            for (var i = 0; i < videos.length; i++) {
              videos[i].setAttribute('playsinline', '');
              if (!hide && videos[i].paused && window.__dycShouldAutoPlay) {
                videos[i].play().catch(function() {});
              }
            }
          }
          window.dycSetVideoHidden = apply;
          apply(window.__dycVideoHidden === true);
          if (!window.__dycObserverInstalled) {
            window.__dycObserverInstalled = true;
            new MutationObserver(function() {
              if (window.__dycVideoHidden === true) apply(true);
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

        audioOverlay = UIView()
        audioOverlay.backgroundColor = UIColor.black.withAlphaComponent(0.94)

        showVideoButton = UIButton(type: .system)
        showVideoButton.setTitle("显示画面", for: .normal)
        showVideoButton.titleLabel?.font = .systemFont(ofSize: 18, weight: .semibold)
        showVideoButton.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        showVideoButton.tintColor = .white
        showVideoButton.layer.cornerRadius = 10
        showVideoButton.translatesAutoresizingMaskIntoConstraints = false

        audioTitleLabel = UILabel()
        audioTitleLabel.textColor = .white
        audioTitleLabel.font = .systemFont(ofSize: 16, weight: .medium)
        audioTitleLabel.textAlignment = .center
        audioTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        audioStatusLabel = UILabel()
        audioStatusLabel.text = "仅音频播放中"
        audioStatusLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        audioStatusLabel.font = .systemFont(ofSize: 14)
        audioStatusLabel.textAlignment = .center
        audioStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        hideVideoButton = UIButton(type: .system)
        hideVideoButton.setTitle("隐藏画面", for: .normal)
        hideVideoButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        hideVideoButton.tintColor = .white
        hideVideoButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        hideVideoButton.layer.cornerRadius = 8
        hideVideoButton.translatesAutoresizingMaskIntoConstraints = false
        hideVideoButton.accessibilityLabel = "隐藏画面"

        exitVideoButton = UIButton(type: .system)
        exitVideoButton.setTitle("退出播放", for: .normal)
        exitVideoButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        exitVideoButton.tintColor = .white
        exitVideoButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        exitVideoButton.layer.cornerRadius = 8
        exitVideoButton.translatesAutoresizingMaskIntoConstraints = false
        exitVideoButton.accessibilityLabel = "退出播放"

        exitAudioButton = UIButton(type: .system)
        exitAudioButton.setTitle("退出播放", for: .normal)
        exitAudioButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        exitAudioButton.tintColor = .white
        exitAudioButton.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        exitAudioButton.layer.cornerRadius = 10
        exitAudioButton.translatesAutoresizingMaskIntoConstraints = false
        exitAudioButton.accessibilityLabel = "退出播放"

        super.init(frame: frame)
        contentController.add(self, name: "dycBridge")
        backgroundColor = .black
        isHidden = true

        webView.navigationDelegate = self
        addSubview(webView)
        addSubview(audioOverlay)
        audioOverlay.addSubview(showVideoButton)
        audioOverlay.addSubview(audioTitleLabel)
        audioOverlay.addSubview(audioStatusLabel)
        audioOverlay.addSubview(exitAudioButton)
        addSubview(hideVideoButton)
        addSubview(exitVideoButton)

        webView.translatesAutoresizingMaskIntoConstraints = false
        audioOverlay.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),

            audioOverlay.topAnchor.constraint(equalTo: topAnchor),
            audioOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            audioOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            audioOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),

            showVideoButton.centerXAnchor.constraint(equalTo: audioOverlay.centerXAnchor),
            showVideoButton.centerYAnchor.constraint(equalTo: audioOverlay.centerYAnchor, constant: -48),
            showVideoButton.widthAnchor.constraint(equalToConstant: 160),
            showVideoButton.heightAnchor.constraint(equalToConstant: 46),

            audioTitleLabel.topAnchor.constraint(equalTo: showVideoButton.bottomAnchor, constant: 24),
            audioTitleLabel.leadingAnchor.constraint(equalTo: audioOverlay.leadingAnchor, constant: 24),
            audioTitleLabel.trailingAnchor.constraint(equalTo: audioOverlay.trailingAnchor, constant: -24),

            audioStatusLabel.topAnchor.constraint(equalTo: audioTitleLabel.bottomAnchor, constant: 6),
            audioStatusLabel.leadingAnchor.constraint(equalTo: audioOverlay.leadingAnchor, constant: 24),
            audioStatusLabel.trailingAnchor.constraint(equalTo: audioOverlay.trailingAnchor, constant: -24),

            exitAudioButton.centerXAnchor.constraint(equalTo: audioOverlay.centerXAnchor),
            exitAudioButton.topAnchor.constraint(equalTo: audioStatusLabel.bottomAnchor, constant: 28),
            exitAudioButton.widthAnchor.constraint(equalToConstant: 160),
            exitAudioButton.heightAnchor.constraint(equalToConstant: 46),

            // Offset past the CarPlay dashboard sidebar so the buttons stay tappable.
            hideVideoButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 100),
            hideVideoButton.topAnchor.constraint(equalTo: topAnchor, constant: 56),
            hideVideoButton.widthAnchor.constraint(equalToConstant: 88),
            hideVideoButton.heightAnchor.constraint(equalToConstant: 36),

            exitVideoButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 100),
            exitVideoButton.topAnchor.constraint(equalTo: hideVideoButton.bottomAnchor, constant: 8),
            exitVideoButton.widthAnchor.constraint(equalToConstant: 88),
            exitVideoButton.heightAnchor.constraint(equalToConstant: 36)
        ])

        showVideoButton.addTarget(self, action: #selector(revealVideo), for: .touchUpInside)
        hideVideoButton.addTarget(self, action: #selector(concealVideo), for: .touchUpInside)
        exitVideoButton.addTarget(self, action: #selector(requestExit), for: .touchUpInside)
        exitAudioButton.addTarget(self, action: #selector(requestExit), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Public

    var isPlaying: Bool { state != .idle }

    func play(rid: String, displayName: String, showVideoImmediately: Bool) {
        currentRID = rid
        currentDisplayName = displayName
        audioTitleLabel.text = displayName
        audioStatusLabel.text = "仅音频播放中"
        isHidden = false

        Task { @MainActor in
            await DouyuAuth.shared.restoreCookies(to: webView)
            let request = DouyuAuth.shared.makeRequest(url: DYCConstants.roomURL(rid))
            webView.load(request)
            applyState(showVideoImmediately ? .video : .audioOnly)
        }
    }

    @objc func revealVideo() {
        applyState(.video)
    }

    @objc func concealVideo() {
        applyState(.audioOnly)
    }

    @objc private func requestExit() {
        onExitRequested?()
    }

    /// Called when returning to the CarPlay list: pause and detach the overlay.
    func stopPlayback() {
        currentRID = nil
        applyVideoHidden(true)
        webView.evaluateJavaScript("document.querySelectorAll('video').forEach(function(v){ v.pause(); });")
        applyState(.idle)
        isHidden = true
    }

    // MARK: - State

    private func applyState(_ newState: State) {
        state = newState
        switch newState {
        case .idle:
            audioOverlay.isHidden = true
            hideVideoButton.isHidden = true
            exitVideoButton.isHidden = true
        case .audioOnly:
            audioOverlay.isHidden = false
            hideVideoButton.isHidden = true
            exitVideoButton.isHidden = true
            applyVideoHidden(true)
        case .video:
            audioOverlay.isHidden = true
            hideVideoButton.isHidden = false
            exitVideoButton.isHidden = false
            applyVideoHidden(false)
        }
    }

    private func applyVideoHidden(_ hidden: Bool) {
        let flag = hidden ? "true" : "false"
        let js = "window.__dycVideoHidden = \(flag); if (window.dycSetVideoHidden) window.dycSetVideoHidden(\(flag));"
        webView.evaluateJavaScript(js)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        applyVideoHidden(state == .audioOnly || state == .idle)
        webView.evaluateJavaScript("window.__dycShouldAutoPlay = true;")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        audioStatusLabel.text = "加载失败，请重试"
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "dycBridge" else { return }
        applyVideoHidden(state == .audioOnly || state == .idle)
    }
}
