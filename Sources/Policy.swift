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
    static func matchesCollapsedBubble(_ target: URL?, bubble: URL, sameSession: Bool, expanded: Bool) -> Bool {
        guard sameSession, !expanded, let target else { return false }
        return target.lastPathComponent == bubble.lastPathComponent
    }

    static func suppressNotification(_ target: URL?, main: URL?, bubble: URL?) -> Bool {
        reading(target, page: main, focused: true) || reading(target, page: bubble, focused: true)
    }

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
        var suppressed = false
        var delivered = false
        var update = false
    }
    private var events = [Event]()
    mutating func cancel() { events.removeAll() }

    private(set) var ready: UUID?
    func pending(_ id: UUID) -> Bool {
        events.contains { $0.id == id && !$0.delivered }
    }

    // Full previews wait for the richest signal. Keep only a short-lived hash after delivery.
    mutating func preview(_ source: Source, at now: Date, target: URL? = nil,
                          title: String? = nil, snippet: String? = nil, baseline: Int = 0,
                          web: Web? = nil, suppress: Bool = false) -> UUID? {
        ready = nil
        events.removeAll { $0.delivered && now.timeIntervalSince($0.at) > 12 }
        let sender = (source == .title ? title.flatMap(PreviewMode.senderFromTitle) : title)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = sender.flatMap { $0.isEmpty || $0 == "Messenger" ? nil : $0 }
        let raw = snippet?.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") ?? ""
        let body = ["收到新訊息","你收到一則新訊息","new message","you have a new message"].contains(raw.lowercased()) ? "" : raw
        let hash = body.isEmpty ? nil : body.hashValue
        var best: Int?
        var score = 0
        for (i,e) in events.enumerated() {
            let upgrade = e.fingerprint == nil && hash != nil && target != nil && target == e.target
            if now.timeIntervalSince(e.at) > (upgrade ? 12 : 6) { continue }
            let sameChat = target != nil && e.target != nil
            if sameChat && target?.lastPathComponent != e.target?.lastPathComponent { continue }
            let sameName = name != nil && name == e.sender
            if !sameChat && name != nil && e.sender != nil && !sameName { continue }
            let sameText = hash != nil && hash == e.fingerprint
            if e.sources.contains(source) && !upgrade {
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
        if suppress { events[i].suppressed = true }
        events[i].sources.insert(source)
        if let target { events[i].target = target }
        if let web { events[i].web = web }
        if let name, source == .web || events[i].sender == nil { events[i].sender = name }
        if events[i].delivered && events[i].fingerprint == nil && hash != nil {
            events[i].update = true
            events[i].delivered = false
        }
        if let hash, !events[i].delivered, source == .web || events[i].snippet == nil {
            events[i].snippet = body
            events[i].fingerprint = hash
        }
        if !events[i].delivered && events[i].snippet != nil && (events[i].sender != nil || events[i].update) {
            ready = events[i].id
        }
        return best == nil ? events[i].id : nil
    }

    // Each signal can explain at most one event. Never merge different known chats.
    mutating func record(_ source: Source, at now: Date, target: URL? = nil,
                         title: String? = nil, snippet: String? = nil, baseline: Int = 0, suppress: Bool = false) -> UUID? {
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
        if suppress { events[i].suppressed = true }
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
        if event.suppressed { return nil }
        if event.sources == [.count] && unread <= event.baseline { return nil }
        return event
    }
}

enum PreviewMode: Int, CaseIterable {
    case hidden, sender, message
    var allowsCountOnlyNotification: Bool { self != .message }
    var label: String { ["只顯示收到新訊息", "顯示傳送者", "顯示傳送者與訊息內容"][rawValue] }

    static func senderFromTitle(_ text: String) -> String? {
        guard let r = text.range(of: #"\s*(?:傳送了訊息|傳送訊息|傳送了相片|傳來|sent you|new message)"#, options: [.regularExpression, .caseInsensitive]),
              r.lowerBound > text.startIndex else { return nil }
        return String(text[..<r.lowerBound])
    }

    func bubbleLines(_ text: (title: String, body: String), name: String, multipleAvatars: Bool) -> [String] {
        // A group with a custom portrait may still have a member prefix in the snippet.
        let memberPrefix = text.body.range(of: #"^[^:：\n]{1,40}[:：](?![/\d])"#, options: .regularExpression) != nil
        let chat = name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if self == .message, !multipleAvatars, !memberPrefix,
           !chat.isEmpty, chat == text.title {
            return [text.body]
        }
        return [text.title, text.body]
    }

    func format(_ sender: String?, _ message: String?) -> (title: String, body: String) {
        func clean(_ s: String?) -> String {
            (s ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        let name = self == .hidden ? "" : clean(sender)
        // Messenger sometimes joins the conversation title directly to the unread label.
        let titlePrefix = name.isEmpty ? "" : "(?:\(NSRegularExpression.escapedPattern(for: name))\\s*)?"
        var text = self == .message ? clean(message).replacingOccurrences(
            of: "^" + titlePrefix + #"未讀訊息\s*[:：]\s*"#, with: "", options: .regularExpression
        ) : ""
        // Keep the sender in group previews when the title is the group name.
        if !name.isEmpty, text.hasPrefix(name) {
            let suffix = text.dropFirst(name.count).drop(while: { $0.isWhitespace })
            if suffix.first == ":" || suffix.first == "：" {
                text = String(suffix.dropFirst().drop(while: { $0.isWhitespace }))
            }
        }
        return (name.isEmpty ? "Messenger" : String(name.prefix(100)),
                text.isEmpty ? "收到新訊息" : String(text.prefix(180)) + (text.count > 180 ? "…" : ""))
    }
}

struct Profile: Codable {
    var id: String      // "default" (the original sign-in) or a UUID string
    var name: String
}

extension Profile {
    static func primaryID(_ list: [Profile], saved: String?) -> String {
        if let saved, list.contains(where: { $0.id == saved }) { return saved }
        return list.first(where: { $0.name == "本帳" })?.id ?? list.first?.id ?? "default"
    }

    func notificationLabel(primary: String) -> String? {
        id == primary ? nil : name
    }
}

enum BubbleMode: Int {
    case off, automatic, pinned
    func accepts(pin: Bool, alreadyPinned: Bool) -> Bool {
        self != .off && (self == .automatic || pin || alreadyPinned)
    }
}
