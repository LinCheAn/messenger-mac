// Messenger for macOS — a small native wrapper around facebook.com/messages
// Features: multiple accounts (each with its own sign-in), native notifications,
// Dock unread badge, stays running when the window is closed, compact UI,
// downloads, file upload, camera/mic for calls, external links open in your browser.

import Cocoa
import Sparkle
import WebKit
import UserNotifications

let messagesURL = URL(string: "https://www.facebook.com/messages/")!
let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

// MARK: - Diagnostic log (~/Library/Logs/Messenger/events.log)

let logURL: URL = {
    let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Messenger", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("events.log")
}()
let logQueue = DispatchQueue(label: "messenger.log")

func dlog(_ text: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date()))  \(text)\n"
    logQueue.async {
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 2_000_000 {
            try? fm.removeItem(at: logURL)
        }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
    }
}

// MARK: - Accounts

/// One signed-in account: its own web view and its own website data (cookies).
@MainActor
final class Session {
    let id: String
    var name: String
    let webView: WKWebView
    var unread = 0
    var lastNumberedTitleAt = Date.distantPast
    var fallback = Fallback()
    var previews = Fallback()
    var signingOut = false
    var latest: [String: UUID] = [:]
    var lastTitle = ""
    let createdAt = Date()
    var bellCount = 0      // Facebook notifications (likes, comments…) included in the title count
    var alertedTexts: [String: Date] = [:]   // title alerts already turned into notifications

    init(id: String, name: String, webView: WKWebView) {
        self.id = id
        self.name = name
        self.webView = webView
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate,
                         WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate,
                         UNUserNotificationCenterDelegate {

    var window: NSWindow!
    var sessions: [String: Session] = [:]
    var current: Session!
    var popupWindows: [NSWindow] = []
    var accountsMenu = NSMenu(title: "帳號")
    var activity: NSObjectProtocol?
    var titleTimer: Timer?
    var titlebar: TitlebarControls!
    lazy var updates = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    lazy var bubbles = ChatBubbles(self)
    @objc func pinChat() { bubbles.pin(current) }
    var settings: SettingsWindowController?

    let defaults = UserDefaults.standard

    var profiles: [Profile] {
        get {
            if let data = defaults.data(forKey: "profiles"),
               let list = try? JSONDecoder().decode([Profile].self, from: data), !list.isEmpty {
                return list
            }
            return [Profile(id: "default", name: "帳號 1")]
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "profiles") }
    }
    var primaryProfileId: String {
        get { Profile.primaryID(profiles, saved: defaults.string(forKey: "primaryProfile")) }
        set { defaults.set(newValue, forKey: "primaryProfile") }
    }

    func resolvePrimary() {
        let resolved = primaryProfileId
        primaryProfileId = resolved
    }

    var currentProfileId: String {
        get { defaults.string(forKey: "currentProfile") ?? "default" }
        set { defaults.set(newValue, forKey: "currentProfile") }
    }
    var compact: Bool {
        get { defaults.object(forKey: "compact") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "compact") }
    }
    var fallbackNotify: Bool {
        get { defaults.object(forKey: "fallbackNotify") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "fallbackNotify") }
    }
    var previewMode: PreviewMode {
        get { PreviewMode(rawValue: defaults.integer(forKey: "notificationPreview")) ?? .hidden }
        set { defaults.set(newValue.rawValue, forKey: "notificationPreview") }
    }
    var zoom: Double {
        get { defaults.object(forKey: "zoom") as? Double ?? 1.0 }
        set { defaults.set(newValue, forKey: "zoom") }
    }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        dlog("launch \(Bundle.main.bundleIdentifier ?? "?")")
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            dlog("notification permission granted=\(granted)")
            center.getNotificationSettings { st in
                dlog("settings auth=\(st.authorizationStatus.rawValue) alert=\(st.alertSetting.rawValue) style=\(st.alertStyle.rawValue)")
                guard st.authorizationStatus == .denied || st.alertSetting == .disabled else { return }
                DispatchQueue.main.async {
                    let a = NSAlert()
                    a.messageText = "Messenger 的系統通知被關掉了"
                    a.informativeText = "請到「系統設定 → 通知 → Messenger」開啟「允許通知」，否則收不到訊息通知。"
                    a.addButton(withTitle: "打開通知設定")
                    a.addButton(withTitle: "稍後")
                    if a.runModal() == .alertFirstButtonReturn,
                       let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }

        // Keep receiving messages while in the background (no App Nap).
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Receive Messenger messages in the background")

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Messenger"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 400)
        window.delegate = self
        if !window.setFrameUsingName("MainWindow") { window.center() }
        window.setFrameAutosaveName("MainWindow")
        titlebar = TitlebarControls(app: self)
        window.addTitlebarAccessoryViewController(titlebar)

        resolvePrimary()
        // Load every account so all of them can send notifications.
        for p in profiles { sessions[p.id] = makeSession(p) }
        let start = sessions[currentProfileId] != nil ? currentProfileId : profiles[0].id
        switchTo(start)
        if CommandLine.arguments.contains("--test-notification") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.testNotification() }
        }

        let t = Timer(timeInterval: 5.0, target: self, selector: #selector(pollTitles), userInfo: nil, repeats: true)
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)   // keeps running while a menu is open
        titleTimer = t
    }

    func makeSession(_ p: Profile) -> Session {
        let config = WKWebViewConfiguration()
        if p.id != "default", let uuid = UUID(uuidString: p.id) {
            config.websiteDataStore = WKWebsiteDataStore(forIdentifier: uuid)   // separate cookies per account
        } else {
            config.websiteDataStore = .default()
        }
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.isElementFullscreenEnabled = true
        // Without this WebKit throttles/suspends pages whose window is hidden or that are
        // not in a window at all (other accounts), so new messages never reach the page.
        do {
            let key = "pageVisibilityBasedProcessSuppressionEnabled"
            let setter = NSSelectorFromString("_set" + key.prefix(1).uppercased() + key.dropFirst() + ":")
            if config.preferences.responds(to: setter) {
                config.preferences.setValue(false, forKey: key)
            } else {
                dlog("WebKit preference not available: \(key)")
            }
        }
        config.userContentController.add(self, name: "bubbleRead")
        config.userContentController.add(self, name: "row")
        config.userContentController.add(self, name: "notify")
        config.userContentController.add(self, name: "title")
        config.userContentController.add(self, name: "bell")
        installUserScripts(config.userContentController)

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = safariUA
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.pageZoom = zoom
        wv.load(URLRequest(url: messagesURL))
        return Session(id: p.id, name: p.name, webView: wv)
    }

    func switchTo(_ id: String) {
        guard let p = profiles.first(where: { $0.id == id }) else { return }
        let s: Session
        if let existing = sessions[p.id] {
            s = existing
        } else {
            s = makeSession(p)
            sessions[p.id] = s
        }
        current = s
        currentProfileId = p.id
        window.contentView = s.webView
        updateWindowTitle()
        rebuildAccountsMenu()
        showMain()
    }

    func updateWindowTitle() {
        window.title = profiles.count > 1 ? "Messenger — \(current.name)" : "Messenger"
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return true
    }

    func showMain() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func suppressNotification(_ s: Session, _ target: URL?) -> Bool {
        let showingMain = s === current && window.isVisible && !window.isMiniaturized
        return Policy.suppressNotification(target, main: showingMain ? s.webView.url : nil,
                                           bubble: bubbles.expandedChat(for: s))
    }

    func isUserLooking(at s: Session) -> Bool {
        s === current && NSApp.isActive && window.isVisible && window.isKeyWindow
    }

    func isSessionWebView(_ wv: WKWebView) -> Bool {
        sessions.values.contains { $0.webView === wv }
    }

    func owner(of view: WKWebView?) -> Session? {
        sessions.values.first { $0.webView === view && !$0.signingOut }
    }

    func installUserScripts(_ ucc: WKUserContentController) {
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addUserScript(WKUserScript(source: chatInfoJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        if compact {
            ucc.addUserScript(WKUserScript(source: compactJS(), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
    }

    // MARK: Window

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === window {           // closing the main window only hides it
            sender.orderOut(nil)
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w !== window else { return }
        popupWindows.removeAll { $0 === w }
    }

    // MARK: Unread badge (from each page title, e.g. "(3) Facebook")

    func refreshBadge() {
        NSApp.dockTile.badgeLabel = Policy.badge(sessions.values.map { $0.unread })
    }

    @objc func pollTitles() {
        for s in sessions.values where !s.signingOut {
            updateCount(s, title: Policy.trustedPage(s.webView.url) ? s.webView.title ?? "" : "")
        }
    }

    func updateCount(_ s: Session, title: String) {
        let now = Date()
        let old = s.unread
        if let n = Policy.count(title) {
            s.lastNumberedTitleAt = now
            s.unread = max(0, n - s.bellCount)
        } else if now.timeIntervalSince(s.lastNumberedTitleAt) > 5 {
            s.unread = 0
        }
        guard old != s.unread else { return }
        refreshBadge()
        refreshControls()
        if s.unread > old, now.timeIntervalSince(s.createdAt) > 20 {
            // Badge sync may lag a delivered message by minutes and carries no chat identity.
            guard previewMode.allowsCountOnlyNotification else {
                if fallbackNotify && Policy.trustedPage(s.webView.url) {
                    dlog("badge increase: rescan only")
                    s.webView.evaluateJavaScript("window.__messengerScan?.()", completionHandler: nil)
                }
                return
            }
            for offset in 0..<min(8, s.unread - old) {
                enqueue(s, .count, baseline: old + offset)
            }
        }
    }

    func enqueuePreview(_ s: Session, _ source: Fallback.Source, target: URL?, title: String?,
                        snippet: String?, baseline: Int = 0, web: Fallback.Web? = nil) {
        let pending = s.previews.preview(source, at: Date(), target: target, title: title,
                                         snippet: snippet, baseline: baseline, web: web,
                                         suppress: suppressNotification(s, target))
        if let ready = s.previews.ready { sendPreview(s, ready) }
        guard let id = pending, s.previews.pending(id) else { return }
        Task { @MainActor [weak s] in
            for step in 1...5 {
                try? await Task.sleep(for: .seconds(1))
                guard let s, self.sessions[s.id] === s, !s.signingOut,
                      s.previews.pending(id), Policy.trustedPage(s.webView.url) else { return }
                if step == 5 { break }
                s.webView.evaluateJavaScript("window.__messengerScan?.() ", completionHandler: nil)
            }
            if let s { self.sendPreview(s, id) }
        }
    }

    func sendPreview(_ s: Session, _ id: UUID) {
        guard let e = s.previews.take(id, unread: s.unread),
              e.web != nil || fallbackNotify, Policy.trustedPage(s.webView.url) else { return }
        dlog("preview sources=\(e.sources.map { String(describing: $0) }.sorted()) body=\(e.snippet != nil) update=\(e.update)")
        let send = {
            self.postNotification(session: s, id: e.web?.id ?? "", tag: e.web?.tag ?? "fallback",
                                  title: e.sender ?? "", body: e.snippet ?? "",
                                  iconURL: e.update ? nil : e.web?.icon, target: e.target, eventID: id, update: e.update)
        }
        if !e.update { send(); return }
        if previewMode == .message, !suppressNotification(s, e.target),
           bubbles.showPreview(s, target: e.target, text: previewMode.format(e.sender, e.snippet),
                               id: id, update: true) { return }
        Task { @MainActor in
            let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
            guard delivered.contains(where: { $0.request.identifier == s.id + "|" + id.uuidString }),
                  self.sessions[s.id] === s, self.previewMode == .message else { return }
            send()
        }
    }

    func enqueue(_ s: Session, _ source: Fallback.Source, target: URL? = nil,
                 title: String? = nil, snippet: String? = nil, baseline: Int = 0) {
        if previewMode == .message && fallbackNotify {
            enqueuePreview(s, source, target: target, title: title, snippet: snippet, baseline: baseline)
            return
        }
        guard fallbackNotify,
              let id = s.fallback.record(source, at: Date(), target: target, title: title, snippet: snippet, baseline: baseline,
                                         suppress: suppressNotification(s, target)) else { return }
        Task { @MainActor [weak s] in
            try? await Task.sleep(for: .seconds(2))
            guard let s, self.sessions[s.id] === s, !s.signingOut, self.fallbackNotify,
                  let event = s.fallback.take(id, unread: s.unread),
                  Policy.trustedPage(s.webView.url) else { return }
            self.postNotification(session: s, id: "", tag: "fallback", title: event.sender ?? "",
                                  body: event.snippet ?? "", iconURL: nil, target: event.target)
        }
    }

    // MARK: Notifications from the page

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        let frame = message.frameInfo
        let origin = frame.securityOrigin
        guard Policy.trusted(origin.protocol, origin.host, origin.port, main: frame.isMainFrame),
              let s = owner(of: message.webView), Policy.trustedPage(s.webView.url) else { return }
        switch message.name {
        case "title":
            guard let title = message.body as? String else { return }
            updateCount(s, title: title)
            handleTitle(session: s, title: title)
            return
        case "bell":
            guard let n = message.body as? Int, (0...9_999_999).contains(n) else { return }
            s.bellCount = n
            updateCount(s, title: s.webView.title ?? s.lastTitle)
            return
        case "bubbleRead":
            if let url = Policy.conversation(message.body as? String) { bubbles.markRead(s, url) }
            return
        case "row":
            if let stats = message.body as? [String:String], let n = Int(stats["sample"] ?? ""),
               let b = Int(stats["bodies"] ?? ""), let f = Int(stats["prefix"] ?? "") {
                dlog("row sample=\(n) bodies=\(b) prefix=\(f)")
                return
            }
            guard let row = message.body as? [String:String],
                  let target = Policy.conversation(row["url"]) else { return }
            bubbles.receive(s, target, row)
            enqueue(s, .row, target: target, title: row["name"].flatMap { $0.isEmpty ? nil : $0 },
                    snippet: previewMode == .message ? row["snippet"] : nil)
            return
        case "notify":
            break
        default:
            return
        }
        guard let d = message.body as? [String: Any] else { return }
        let target = Policy.conversation(d["target"] as? String)
        if previewMode == .message {
            let web = Fallback.Web(id: d["id"] as? String ?? UUID().uuidString,
                                   tag: d["tag"] as? String ?? "",
                                   icon: (d["icon"] as? String).flatMap { URL(string: $0) })
            enqueuePreview(s, .web, target: target, title: d["title"] as? String,
                           snippet: d["body"] as? String, web: web)
            return
        }
        _ = s.fallback.record(.web, at: Date(), target: target, title: d["title"] as? String)
        let icon = (d["icon"] as? String).flatMap { URL(string: $0) }
        postNotification(session: s,
                         id: d["id"] as? String ?? UUID().uuidString,
                         tag: d["tag"] as? String ?? "",
                         title: d["title"] as? String ?? "Messenger",
                         body: d["body"] as? String ?? "",
                         iconURL: icon, target: target)
    }

    /// Facebook alternates the tab title with e.g. "王小明 傳送了訊息給你" when a message arrives
    /// in the background; that text becomes a notification when no web notification came.
    func handleTitle(session s: Session, title: String) {
        guard title != s.lastTitle else { return }
        s.lastTitle = title
        let text = title.replacingOccurrences(of: #"^\(\d+\+?\)\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        if text.isEmpty || lower.contains("facebook") || lower.contains("messenger")
            || text.hasSuffix("...") || text.hasSuffix("…") { return }   // e.g. "Redirecting..."

        let now = Date()
        guard ["傳送了訊息", "傳送訊息", "sent you", "new message", "傳來", "傳送了相片"].contains(where: lower.contains),
              fallbackNotify else { return }
        s.alertedTexts = s.alertedTexts.filter { now.timeIntervalSince($0.value) < 2 }
        guard s.alertedTexts[text] == nil else { return }
        s.alertedTexts[text] = now
        enqueue(s, .title, title: text)
    }

    func postNotification(session s: Session, id: String, tag: String, title: String, body: String, iconURL: URL?, target: URL? = nil, eventID: UUID? = nil, update: Bool = false) {
        guard !s.signingOut, !suppressNotification(s, target) else { return }
        dlog("notification requested")
        let content = UNMutableNotificationContent()
        let mode = previewMode
        let preview = mode.format(title, body)
        if !update && bubbles.showPreview(s, target: target, text: preview, id: eventID, update: false) { return }
        content.title = preview.title
        if let label = Profile(id: s.id, name: s.name).notificationLabel(primary: primaryProfileId) { content.subtitle = label }
        content.body = preview.body
        if !update { content.sound = .default }
        content.userInfo = ["jsId": id, "profile": s.id, "update": update]
        if let target { content.userInfo["target"] = target.absoluteString }
        content.threadIdentifier = s.id + "|" + tag
        let identifier = s.id + "|" + (eventID ?? UUID()).uuidString

        let token = UUID()
        s.latest[identifier] = token
        guard mode != .hidden, let iconURL, Policy.avatar(iconURL) else {
            s.latest[identifier] = nil
            Self.deliver(identifier: identifier, content: content)
            return
        }
        // Attach the sender's avatar if it downloads; otherwise send without it.
        Task { @MainActor [weak s] in
            let attachment = await Avatar.fetch(iconURL)
            guard let s, self.sessions[s.id] === s, s.latest[identifier] == token else {
                if let attachment { try? FileManager.default.removeItem(at: attachment.url) }
                return
            }
            s.latest[identifier] = nil
            if self.suppressNotification(s, target) {
                if let attachment { try? FileManager.default.removeItem(at: attachment.url) }
                return
            }
            if self.previewMode.rawValue < mode.rawValue {
                let reduced = self.previewMode.format(title, body)
                content.title = reduced.title
                content.body = reduced.body
            }
            if let attachment {
                if self.previewMode == .hidden { try? FileManager.default.removeItem(at: attachment.url) }
                else { content.attachments = [attachment] }
            }
            Self.deliver(identifier: identifier, content: content)
        }
    }

    nonisolated static func deliver(identifier: String, content: UNNotificationContent) {
        let req = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        let files = content.attachments.map { $0.url }
        UNUserNotificationCenter.current().add(req) { error in
            if error != nil {
                for file in files { try? FileManager.default.removeItem(at: file) }
            }
            dlog(error == nil ? "notification accepted" : "notification failed")
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.userInfo["update"] as? Bool == true ? [.list] : [.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let jsId = (info["jsId"] as? String) ?? ""
        let target = Policy.conversation(info["target"] as? String)
        let profileId = (info["profile"] as? String) ?? ""
        Task { @MainActor in
            defer { completionHandler() }
            guard let s = self.sessions[profileId], !s.signingOut else { return }
            self.switchTo(profileId)
            guard Policy.trustedPage(s.webView.url) else { return }
            let handled = try? await s.webView.callAsyncJavaScript(
                "return window.__nativeNotificationClicked?.(id, path) === true",
                arguments: ["id": jsId, "path": target?.path ?? ""], in: nil, contentWorld: .page)
            guard handled as? Bool != true, self.current === s, !s.signingOut else { return }
            if let target { s.webView.load(URLRequest(url: target)) }
            else { dlog("notification target expired") }
        }
    }

    // MARK: Navigation

    func isExternal(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "mailto" || scheme == "tel" { return true }
        guard scheme == "http" || scheme == "https" else { return false }   // about:, blob:, data: stay inside
        let host = (url.host ?? "").lowercased()
        if host == "l.facebook.com" || host == "lm.facebook.com" { return true }  // outbound link redirector
        let inside = ["facebook.com", "messenger.com", "fbcdn.net", "fbsbx.com", "facebook.net"]
        return !inside.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download); return
        }
        let isPopup = !isSessionWebView(webView)
        if let url = navigationAction.request.url,
           navigationAction.targetFrame?.isMainFrame ?? true,
           isExternal(url),
           navigationAction.navigationType == .linkActivated || isPopup {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            // A blank popup that only existed to open an outside link: close it.
            if isPopup, webView.url == nil || webView.url?.absoluteString == "about:blank" {
                webView.window?.close()
            }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    // Popups: outside links go to your browser; Facebook popups (e.g. calls) get their own window.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, isExternal(url) {
            NSWorkspace.shared.open(url)
            return nil
        }
        let popup = WKWebView(frame: .zero, configuration: configuration)   // same account as the opener
        popup.customUserAgent = safariUA
        popup.navigationDelegate = self
        popup.uiDelegate = self
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0,
                                             width: windowFeatures.width?.doubleValue ?? 900,
                                             height: windowFeatures.height?.doubleValue ?? 680),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Messenger"
        w.isReleasedWhenClosed = false
        w.contentView = popup
        w.delegate = self
        w.center()
        popupWindows.append(w)
        w.makeKeyAndOrderFront(nil)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        if !isSessionWebView(webView), let w = webView.window { w.close() }
    }

    // MARK: Page UI (file picker, alerts, camera/mic)

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.begin { result in completionHandler(result == .OK ? panel.urls : nil) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "確定")
        alert.addButton(withTitle: "取消")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let ok = Policy.trusted(origin.protocol, origin.host, origin.port, main: frame.isMainFrame)
            && Policy.trustedPage(webView.url)
        decisionHandler(ok ? .prompt : .deny)
    }

    // MARK: Downloads (saved to ~/Downloads)

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let base = (suggestedFilename as NSString).deletingPathExtension
        let ext = (suggestedFilename as NSString).pathExtension
        var dest = dir.appendingPathComponent(suggestedFilename)
        var i = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(i)" : "\(base) \(i).\(ext)")
            i += 1
        }
        completionHandler(dest)
    }

    // MARK: Account actions

    func prompt(title: String, message: String, defaultValue: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "確定")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultValue
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? defaultValue : text
    }

    func confirm(_ title: String, _ message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc func addAccount() {
        guard let name = prompt(title: "新增帳號",
                                message: "替這個帳號取個名字（只用來在選單裡辨識）。接著在視窗裡登入另一個 Facebook 帳號即可。",
                                defaultValue: "帳號 \(profiles.count + 1)") else { return }
        let p = Profile(id: UUID().uuidString, name: name)
        profiles = profiles + [p]
        switchTo(p.id)
    }

    @objc func renameAccount() { renameProfile(current.id) }
    @objc func signOutAccount() { signOutProfile(current.id) }
    @objc func removeAccount() { removeProfile(current.id) }

    func renameProfile(_ id: String) {
        guard let s = sessions[id],
              let name = prompt(title: "重新命名帳號", message: "", defaultValue: s.name) else { return }
        var list = profiles
        if let i = list.firstIndex(where: { $0.id == id }) { list[i].name = name }
        profiles = list
        s.name = name
        updateWindowTitle()
        rebuildAccountsMenu()
    }

    func retire(_ s: Session) {
        bubbles.removeAccount(s.id)
        s.signingOut = true
        s.unread = 0
        s.fallback = Fallback()
        s.previews.cancel()
        s.latest.removeAll()
        refreshBadge()
        let store = s.webView.configuration.websiteDataStore
        for w in popupWindows {
            if let wv = w.contentView as? WKWebView, wv.configuration.websiteDataStore === store { w.close() }
        }
        let center = UNUserNotificationCenter.current()
        let id = s.id
        center.getDeliveredNotifications { items in
            let ids = items.map(\.request).filter { $0.content.userInfo["profile"] as? String == id }
            center.removeDeliveredNotifications(withIdentifiers: ids.map(\.identifier))
        }
    }

    func signOutProfile(_ id: String) {
        guard let s = sessions[id], !s.signingOut else { return }
        guard confirm("登出「\(s.name)」？",
                      "會清除這個帳號在 App 裡的登入資料，之後可以在視窗裡重新登入（也可以換成別的 Facebook 帳號）。",
                      button: "登出") else { return }
        retire(s)
        s.webView.stopLoading()
        s.webView.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
            Task { @MainActor in
                guard self.sessions[s.id] === s else { return }
                let replacement = self.makeSession(Profile(id: s.id, name: s.name))
                self.sessions[s.id] = replacement
                if self.current === s { self.switchTo(s.id) } else { self.rebuildAccountsMenu() }
            }
        }
    }

    func removeProfile(_ id: String) {
        guard let s = sessions[id] else { return }
        guard profiles.count > 1 else {
            NSAlert(error: NSError(domain: "Messenger", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "至少要保留一個帳號。想換帳號的話請用「登出目前帳號」。"])).runModal()
            return
        }
        guard confirm("移除「\(s.name)」？",
                      "會從 App 移除這個帳號並刪除它在 App 裡的登入資料，不會影響你的 Facebook 帳號本身。",
                      button: "移除") else { return }
        let store = s.webView.configuration.websiteDataStore
        let wasCurrent = s === current
        retire(s)
        profiles = profiles.filter { $0.id != s.id }
        resolvePrimary()
        sessions[s.id] = nil
        if wasCurrent { switchTo(profiles[0].id) } else { updateWindowTitle(); rebuildAccountsMenu() }

        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        if let uuid = UUID(uuidString: s.id) {
            // Remove the account's storage once its web view is gone.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                WKWebsiteDataStore.remove(forIdentifier: uuid) { _ in }
            }
        }
    }

    @objc func switchFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        switchTo(id)
    }

    // MARK: Menu

    func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "關於 Messenger", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(withTitle: "檢查更新…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                        keyEquivalent: "").target = updates
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "設定…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隱藏 Messenger", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "結束 Messenger", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "編輯")
        edit.addItem(withTitle: "還原", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪下", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷貝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "貼上", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全選", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let view = NSMenu(title: "顯示方式")
        view.addItem(withTitle: "重新載入", action: #selector(reloadPage), keyEquivalent: "r").target = self
        view.addItem(withTitle: "回到聊天首頁", action: #selector(goHome), keyEquivalent: "H").target = self
        view.addItem(.separator())
        view.addItem(withTitle: "放大", action: #selector(zoomIn), keyEquivalent: "=").target = self
        view.addItem(withTitle: "縮小", action: #selector(zoomOut), keyEquivalent: "-").target = self
        view.addItem(withTitle: "實際大小", action: #selector(zoomReset), keyEquivalent: "0").target = self
        viewItem.submenu = view

        let accountsItem = NSMenuItem(); main.addItem(accountsItem)
        accountsMenu.delegate = self
        accountsItem.submenu = accountsMenu

        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let win = NSMenu(title: "視窗")
        win.addItem(withTitle: "關閉視窗", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "縮到最小", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(.separator())
        win.addItem(withTitle: "Messenger", action: #selector(showMainAction), keyEquivalent: "1").target = self
        windowItem.submenu = win

        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }

    func rebuildAccountsMenu() {
        accountsMenu.removeAllItems()
        for (i, p) in profiles.enumerated() {
            let n = sessions[p.id]?.unread ?? 0
            let item = NSMenuItem(title: n > 0 ? "\(p.name)（\(n)）" : p.name,
                                  action: #selector(switchFromMenu(_:)),
                                  keyEquivalent: i < 9 ? "\(i + 1)" : "")
            item.keyEquivalentModifierMask = [.command, .option]
            item.representedObject = p.id
            item.target = self
            item.state = (p.id == current?.id) ? .on : .off
            accountsMenu.addItem(item)
        }
        accountsMenu.addItem(.separator())
        accountsMenu.addItem(withTitle: "新增帳號…", action: #selector(addAccount), keyEquivalent: "").target = self
        accountsMenu.addItem(withTitle: "重新命名目前帳號…", action: #selector(renameAccount), keyEquivalent: "").target = self
        accountsMenu.addItem(withTitle: "登出目前帳號…", action: #selector(signOutAccount), keyEquivalent: "").target = self
        accountsMenu.addItem(withTitle: "移除目前帳號…", action: #selector(removeAccount), keyEquivalent: "").target = self
        accountsMenu.addItem(.separator())
        accountsMenu.addItem(withTitle: "管理帳號…", action: #selector(manageAccounts), keyEquivalent: "").target = self
        refreshControls()
    }

    /// Keeps the title-bar account switcher and the Settings window in step with the app.
    func refreshControls() {
        titlebar?.refresh()
        if settings?.window?.isVisible == true { settings?.refresh() }
    }

    @objc func openSettings() { showSettings(tab: 0) }
    @objc func manageAccounts() { showSettings(tab: 1) }
    func showSettings(tab: Int) {
        if settings == nil { settings = SettingsWindowController(app: self) }
        settings?.show(tab: tab)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === accountsMenu { rebuildAccountsMenu() }   // refresh unread counts when opened
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(removeAccount) {
            return profiles.count > 1
        }
        return true
    }

    func setCompact(_ on: Bool) {
        guard on != compact else { return }
        compact = on
        for s in sessions.values {
            installUserScripts(s.webView.configuration.userContentController)
            s.webView.reload()
        }
    }

    func setFallback(_ on: Bool) {
        fallbackNotify = on
        if !on { for s in sessions.values { s.fallback.cancel() } }
    }

    func setPreviewMode(_ mode: PreviewMode) { previewMode = mode; bubbles.dismissPreviews(); bubbles.refresh() }

    @objc func testNotification() {
        postNotification(session: current, id: UUID().uuidString, tag: "", title: "小明（測試）",
                         body: "晚上一起吃飯嗎？", iconURL: nil)
    }

    @objc func openLog() {
        if !FileManager.default.fileExists(atPath: logURL.path) { try? Data().write(to: logURL) }
        NSWorkspace.shared.open(logURL)
    }

    @objc func reloadPage() { current.webView.reload() }
    @objc func goHome() { current.webView.load(URLRequest(url: messagesURL)); showMain() }
    @objc func showMainAction() { showMain() }

    @objc func zoomIn() { guard !bubbles.adjustZoom(0.1) else { return }; setZoom(min(zoom + 0.1, 2.0)) }
    @objc func zoomOut() { guard !bubbles.adjustZoom(-0.1) else { return }; setZoom(max(zoom - 0.1, 0.6)) }
    @objc func zoomReset() { guard !bubbles.adjustZoom(0) else { return }; setZoom(1.0) }
    func setZoom(_ z: Double) {
        let z = (min(max(z, 0.6), 2.0) * 10).rounded() / 10
        zoom = z
        for s in sessions.values { s.webView.pageZoom = z }
        refreshControls()
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

extension AppDelegate {
    @objc func toggleChatInfo() {
        guard let web = current?.webView, Policy.trustedPage(web.url) else { return }
        web.evaluateJavaScript(toggleChatInfoJS) { result, _ in
            if result as? Bool != true { NSSound.beep() }
        }
    }
}
