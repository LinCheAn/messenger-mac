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

extension Policy {
    static func reading(_ target: URL?, page: URL?, focused: Bool) -> Bool {
        guard focused, let target, let current = conversation(page?.absoluteString) else { return false }
        return target.lastPathComponent == current.lastPathComponent
    }
}

struct Fallback {
    enum Source { case count, title, row, web }
    struct Web {
        let id: String
        let tag: String
        let icon: URL?
    }
    struct Event {
        var web: Web?
        var fingerprint: Int?
        let id = UUID()
        let at: Date
        var sources: Set<Source>
        var target: URL?
        var title: String?
        var sender: String?
        var snippet: String?
        var baseline: Int
        var delivered = false
    }
    private var events = [Event]()
    mutating func cancel() { events.removeAll() }

    // Full previews wait for the richest signal. Keep only a short-lived hash after delivery.
    mutating func preview(_ source: Source, at now: Date, target: URL? = nil,
                          title: String? = nil, snippet: String? = nil, baseline: Int = 0,
                          web: Web? = nil) -> UUID? {
        events.removeAll { $0.delivered && now.timeIntervalSince($0.at) > 6 }
        let sender = (source == .title ? title.flatMap(PreviewMode.senderFromTitle) : title)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = sender.flatMap { $0.isEmpty || $0 == "Messenger" ? nil : $0 }
        let body = snippet?.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") ?? ""
        let hash = body.isEmpty ? nil : body.hashValue
        var best: Int?
        var score = 0
        for (i,e) in events.enumerated() where now.timeIntervalSince(e.at) <= 6 {
            let sameChat = target != nil && e.target != nil
            if sameChat && target?.lastPathComponent != e.target?.lastPathComponent { continue }
            let sameName = name != nil && name == e.sender
            if !sameChat && name != nil && e.sender != nil && !sameName { continue }
            let sameText = hash != nil && hash == e.fingerprint
            if e.sources.contains(source) {
                if source == .web, let web, e.web?.id == web.id { return nil }
                if (source == .row || source == .web) && (sameChat || sameName) && sameText { return nil }
                if source == .title && sameName { return nil }
                continue
            }
            if hash != nil && e.fingerprint != nil && !sameText {
                guard let previous = e.snippet, previous.hasSuffix(": " + body) ||
                    body.hasSuffix(": " + previous) || previous.hasSuffix("：" + body) ||
                    body.hasSuffix("：" + previous) else { continue }
            }
            let rank: Int
            if sameChat { rank = 5 }
            else if sameText { rank = 4 }
            else if sameName { rank = 3 }
            else if source == .count || e.sources == [.count] { rank = 1 }
            else { continue }
            if rank > score { best = i; score = rank }
        }
        let i = best ?? events.count
        if best == nil {
            events.append(Event(at: now, sources: [], target: target, title: nil, baseline: baseline))
        }
        events[i].sources.insert(source)
        if let target { events[i].target = target }
        if let web { events[i].web = web }
        if let name, source == .web || events[i].sender == nil { events[i].sender = name }
        if let hash, !events[i].delivered, source == .web || events[i].snippet == nil {
            events[i].snippet = body
            events[i].fingerprint = hash
        }
        return best == nil ? events[i].id : nil
    }

    // Each signal can explain at most one event. Never merge different known chats.
    mutating func record(_ source: Source, at now: Date, target: URL? = nil,
                         title: String? = nil, snippet: String? = nil, baseline: Int = 0) -> UUID? {
        events.removeAll { $0.delivered && now.timeIntervalSince($0.at) > 3 }
        let index = events.firstIndex { e in
            guard !e.sources.contains(source), now.timeIntervalSince(e.at) <= 2 else { return false }
            if let target, let other = e.target {
                return target.lastPathComponent == other.lastPathComponent
            }
            if e.delivered { return false }
            if source == .count || e.sources == [.count] { return true }
            if let title, let prior = e.title { return title.contains(prior) || prior.contains(title) }
            return false
        }
        let i = index ?? events.count
        if index == nil {
            events.append(Event(at: now, sources: [], target: target, title: title, baseline: baseline))
        }
        events[i].sources.insert(source)
        if let target { events[i].target = target }
        if source == .title || events[i].title == nil { events[i].title = title }
        if source == .row {
            if let title { events[i].sender = title }
            events[i].snippet = snippet
        } else if source == .title, events[i].sender == nil, let title {
            events[i].sender = PreviewMode.senderFromTitle(title)
        }
        if source == .web { events[i].delivered = true }
        if events[i].delivered { events[i].snippet = nil }
        return index == nil && source != .web ? events[i].id : nil
    }

    mutating func take(_ id: UUID, unread: Int) -> Event? {
        guard let i = events.firstIndex(where: { $0.id == id }), !events[i].delivered else { return nil }
        events[i].delivered = true
        let event = events[i]
        events[i].snippet = nil
        if event.sources == [.count] && unread <= event.baseline { return nil }
        return event
    }
}

enum PreviewMode: Int, CaseIterable {
    case hidden, sender, message
    var label: String { ["只顯示收到新訊息", "顯示傳送者", "顯示傳送者與訊息內容"][rawValue] }

    static func senderFromTitle(_ text: String) -> String? {
        guard let r = text.range(of: #"\s*(?:傳送了訊息|傳送訊息|傳送了相片|傳來|sent you|new message)"#, options: [.regularExpression, .caseInsensitive]),
              r.lowerBound > text.startIndex else { return nil }
        return String(text[..<r.lowerBound])
    }

    func format(_ sender: String?, _ message: String?) -> (title: String, body: String) {
        func clean(_ s: String?) -> String {
            (s ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        let name = self == .hidden ? "" : clean(sender)
        let text = self == .message ? clean(message) : ""
        return (name.isEmpty ? "Messenger" : String(name.prefix(100)),
                text.isEmpty ? "收到新訊息" : String(text.prefix(180)) + (text.count > 180 ? "…" : ""))
    }
}
