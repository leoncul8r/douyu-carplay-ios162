import Foundation
import WebKit
import Security

/// Persists Douyu login cookies in the Keychain and shares them with both
/// the login WebView and the CarPlay playback WebView.
final class DouyuAuth {
    static let shared = DouyuAuth()

    private let service = DYCConstants.keychainService
    private let account = "douyu.cookies"

    private init() {}

    // MARK: - Keychain

    private func saveData(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    private func loadData() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private func deleteData() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Session

    func storedCookies() -> [HTTPCookie] {
        guard let data = loadData(),
              let propsList = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return propsList.compactMap { dict -> HTTPCookie? in
            var props: [HTTPCookiePropertyKey: Any] = [:]
            for (key, value) in dict {
                let propKey = HTTPCookiePropertyKey(rawValue: key)
                if propKey == .expires, let seconds = value as? TimeInterval {
                    props[propKey] = Date(timeIntervalSince1970: seconds)
                } else {
                    props[propKey] = value
                }
            }
            return HTTPCookie(properties: props)
        }
    }

    func isLoggedIn() -> Bool {
        let names = Set(storedCookies().map { $0.name })
        return !names.isDisjoint(with: ["acf_uid", "acf_auth", "acf_nickname"])
    }

    func cookieHeader() -> String {
        storedCookies()
            .filter { $0.domain.contains("douyu.com") }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    func applyCookies(to request: inout URLRequest) {
        let header = cookieHeader()
        if !header.isEmpty {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
        request.setValue(DYCConstants.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://m.douyu.com/", forHTTPHeaderField: "Referer")
    }

    func makeRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        applyCookies(to: &request)
        return request
    }

    @MainActor
    func restoreCookies(to webView: WKWebView) async {
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let existing = await allCookies(in: store)
        for cookie in existing where cookie.domain.contains("douyu.com") {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.delete(cookie) { continuation.resume() }
            }
        }
        for cookie in storedCookies() {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.setCookie(cookie) { continuation.resume() }
            }
        }
    }

    @MainActor
    func captureCookies(from webView: WKWebView) async {
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let cookies = await allCookies(in: store).filter { $0.domain.contains("douyu.com") }
        let props = cookies.compactMap { cookie -> [String: Any]? in
            var p: [String: Any] = [
                HTTPCookiePropertyKey.name.rawValue: cookie.name,
                HTTPCookiePropertyKey.value.rawValue: cookie.value,
                HTTPCookiePropertyKey.domain.rawValue: cookie.domain,
                HTTPCookiePropertyKey.path.rawValue: cookie.path
            ]
            if let expires = cookie.expiresDate {
                p[HTTPCookiePropertyKey.expires.rawValue] = expires.timeIntervalSince1970
            }
            if cookie.isSecure {
                p[HTTPCookiePropertyKey.secure.rawValue] = true
            }
            return p
        }
        guard JSONSerialization.isValidJSONObject(props),
              let data = try? JSONSerialization.data(withJSONObject: props) else { return }
        saveData(data)
    }

    @MainActor
    func clearSession(webView: WKWebView? = nil) async {
        deleteData()
        if let webView {
            let store = webView.configuration.websiteDataStore.httpCookieStore
            let cookies = await allCookies(in: store)
            for cookie in cookies where cookie.domain.contains("douyu.com") {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.delete(cookie) { continuation.resume() }
                }
            }
        }
    }

    private func allCookies(in store: WKHTTPCookieStore) async -> [HTTPCookie] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[HTTPCookie], Never>) in
            store.getAllCookies { continuation.resume(returning: $0) }
        }
    }
}
