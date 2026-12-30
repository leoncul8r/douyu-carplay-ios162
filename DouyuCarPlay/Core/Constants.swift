import Foundation

enum DYCConstants {
    /// iPhone Mobile Safari UA. Required so Douyu serves the mobile H5 page
    /// and its mobile player (the desktop player calls requestFullscreen(),
    /// which does not exist in WKWebView on iOS).
    static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.2 Mobile/15E148 Safari/604.1"

    static let appGroupID = "group.com.leoncul8r.douyucarplay.shared"
    static let keychainService = "com.leoncul8r.douyucarplay.session"

    static let loginURL = URL(string: "https://passport.douyu.com/")!
    static let mobileBaseURL = "https://m.douyu.com/"
    static let repositoryURL = URL(string: "https://github.com/leoncul8r/douyu-carplay-ios162")!

    static func roomURL(_ rid: String) -> URL {
        URL(string: "https://m.douyu.com/\(rid)")!
    }
}
