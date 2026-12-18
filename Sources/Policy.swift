import Foundation

enum Policy {
    static let hosts = ["www.facebook.com", "facebook.com", "web.facebook.com",
                        "messenger.com", "www.messenger.com"]

    static func trusted(_ scheme: String, _ host: String, _ port: Int, main: Bool) -> Bool {
        main && scheme.lowercased() == "https" && hosts.contains(host.lowercased())
            && (port == 0 || port == 443)
    }

    static func trustedPage(_ url: URL?) -> Bool {
        guard let url, let host = url.host, url.port != 0 else { return false }
        return trusted(url.scheme ?? "", host, url.port ?? 443, main: true)
    }

    // Only carry an explicit numeric thread route across a page reload.
    static func conversation(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), trustedPage(url),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil,
              parts.percentEncodedPath.range(of: #"^/messages/(e2ee/)?t/[0-9]{1,32}/?$"#,
                                            options: .regularExpression) != nil else { return nil }
        return URL(string: "https://www.facebook.com" + parts.percentEncodedPath)
    }

    static func avatar(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.scheme == "https",
              url.user == nil, url.password == nil, (url.port ?? 443) == 443 else { return false }
        return host.hasSuffix(".fbcdn.net") || host == "platform-lookaside.fbsbx.com"
    }

    static func count(_ title: String) -> Int? {
        guard let r = title.range(of: #"^\((\d{1,7})\+?\)"#, options: .regularExpression) else { return nil }
        return Int(String(title[r].filter { $0.isNumber }))
    }

    static func badge(_ counts: [Int]) -> String? {
        let total = counts.reduce(0, +)
        return total > 0 ? String(total) : nil
    }
}

struct Fallback {
    private(set) var lastWeb = Date.distantPast
    private(set) var pending: (at: Date, count: Int, title: String?)?

    mutating func cancel() { pending = nil }

    mutating func receivedWeb(at now: Date) {
        lastWeb = now
        pending = nil
    }

    mutating func schedule(at now: Date, count: Int, title: String? = nil) {
        guard now.timeIntervalSince(lastWeb) > 4 else { return }
        if let p = pending {
            pending = (p.at, max(p.count, count), title ?? p.title)
        } else {
            pending = (now, count, title)
        }
    }

    mutating func take(at now: Date, unread: Int) -> String? {
        guard let p = pending, now.timeIntervalSince(p.at) >= 2 else { return nil }
        pending = nil
        if let title = p.title { return title }
        return unread >= p.count && p.count > 0 ? "有 \(unread) 則未讀" : nil
    }
}
