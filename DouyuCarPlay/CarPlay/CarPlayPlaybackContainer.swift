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
    /// Lets the scene enable touch on the overlay root only while playback is active.
    var onVisibilityChanged: ((Bool) -> Void)?

    override init(frame: CGRect) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let contentController = WKUserContentController()
        let js = """
        (function() {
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
                if (v.paused && window.__dycShouldAutoPlay) {
                  v.play().catch(function() {});
                }
              }
            }
            window.dispatchEvent(new Event('resize'));
          }
          window.dycSetVideoHidden = apply;
          apply(window.__dycVideoHidden === true);
          if (!window.__dycObserverInstalled) {
            window.__dycObserverInstalled = true;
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
        hideVideoButton.setTitle("隐\n藏\n画\n面", for: .normal)
        hideVideoButton.titleLabel?.numberOfLines = 0
        hideVideoButton.titleLabel?.textAlignment = .center
        hideVideoButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        hideVideoButton.tintColor = .white
        hideVideoButton.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        hideVideoButton.layer.cornerRadius = 12
        hideVideoButton.translatesAutoresizingMaskIntoConstraints = false
        hideVideoButton.accessibilityLabel = "隐藏画面"

        exitVideoButton = UIButton(type: .system)
        exitVideoButton.setTitle("退\n出\n播\n放", for: .normal)
        exitVideoButton.titleLabel?.numberOfLines = 0
        exitVideoButton.titleLabel?.textAlignment = .center
        exitVideoButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        exitVideoButton.tintColor = .white
        exitVideoButton.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        exitVideoButton.layer.cornerRadius = 12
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

            // Vertical buttons placed well past the CarPlay dashboard sidebar.
            hideVideoButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 160),
            hideVideoButton.topAnchor.constraint(equalTo: topAnchor, constant: 56),
            hideVideoButton.widthAnchor.constraint(equalToConstant: 46),
            hideVideoButton.heightAnchor.constraint(equalToConstant: 124),

            exitVideoButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 160),
            exitVideoButton.topAnchor.constraint(equalTo: hideVideoButton.bottomAnchor, constant: 12),
            exitVideoButton.widthAnchor.constraint(equalToConstant: 46),
            exitVideoButton.heightAnchor.constraint(equalToConstant: 124)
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
        onVisibilityChanged?(newState != .idle)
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
