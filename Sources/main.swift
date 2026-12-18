// Messenger for macOS — a small native wrapper around facebook.com/messages
// Features: multiple accounts (each with its own sign-in), native notifications,
// Dock unread badge, stays running when the window is closed, compact UI,
// downloads, file upload, camera/mic for calls, external links open in your browser.

import Cocoa
import WebKit
import UserNotifications

let messagesURL = URL(string: "https://www.facebook.com/messages/")!
let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

// MARK: - Injected scripts

/// Replaces window.Notification so Facebook's web notifications are forwarded
/// to the native app (WKWebView has no working Notification API of its own).
let bridgeJS = """
(() => {
  const post = (p) => { try { window.webkit.messageHandlers.notify.postMessage(p); } catch (e) {} };
  const abs = (u) => { try { return u ? new URL(u, location.href).href : ''; } catch (e) { return ''; } };
  const live = new Map();
  class NativeNotification extends EventTarget {
    constructor(title, options) {
      super();
      options = options || {};
      this.title = String(title == null ? '' : title);
      this.body = String(options.body || '');
      this.tag = String(options.tag || '');
      this.icon = options.icon || '';
      this.data = options.data == null ? null : options.data;
      this.onclick = null; this.onshow = null; this.onclose = null; this.onerror = null;
      this._id = 'n' + Date.now() + Math.random().toString(36).slice(2);
      live.set(this._id, this);
      if (live.size > 100) { live.delete(live.keys().next().value); }
      post({ id: this._id, title: this.title, body: this.body, tag: this.tag, icon: abs(this.icon) });
      setTimeout(() => {
        const ev = new Event('show');
        this.dispatchEvent(ev);
        if (typeof this.onshow === 'function') this.onshow(ev);
      }, 0);
    }
    close() { live.delete(this._id); }
    static get permission() { return 'granted'; }
    static requestPermission(cb) { if (typeof cb === 'function') cb('granted'); return Promise.resolve('granted'); }
  }
  window.__nativeNotificationClicked = (id) => {
    const n = live.get(id);
    if (!n) return false;
    const ev = new Event('click', { cancelable: true });
    n.dispatchEvent(ev);
    if (typeof n.onclick === 'function') n.onclick(ev);
    return true;
  };
  Object.defineProperty(window, 'Notification', { value: NativeNotification, writable: true, configurable: true });
  // Facebook may show notifications through its service worker registration instead.
  try {
    if (window.ServiceWorkerRegistration) {
      ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
        new NativeNotification(title, options); return Promise.resolve();
      };
      ServiceWorkerRegistration.prototype.getNotifications = function () { return Promise.resolve([]); };
    }
  } catch (e) {}
  // Report title changes (Facebook flashes "X sent you a message" in background tabs).
  const sendTitle = () => { try { window.webkit.messageHandlers.title.postMessage(document.title || ''); } catch (e) {} };
  const watchTitle = () => {
    sendTitle();
    new MutationObserver(sendTitle).observe(document.head || document.documentElement,
      { subtree: true, childList: true, characterData: true });
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', watchTitle); else watchTitle();
  let lastBell = -1;
  setInterval(() => {
    let n = 0;
    for (const el of document.querySelectorAll('[aria-label]')) {
      const l = el.getAttribute('aria-label') || '';
      const m = l.match(/^(?:通知|Notifications)[，,]\\s*(\\d+)\\s*(?:則未讀|unread)/i);
      if (m) { n = parseInt(m[1], 10); break; }
    }
    if (n !== lastBell) {
      lastBell = n;
      try { window.webkit.messageHandlers.bell.postMessage(n); } catch (e) {}
    }
  }, 1500);
  window.addEventListener('load', () => {
    try {
      window.webkit.messageHandlers.diag.postMessage(
        'page loaded ' + location.pathname + ' sw=' + ('serviceWorker' in navigator) +
        ' push=' + ('PushManager' in window) + ' visibility=' + document.visibilityState);
    } catch (e) {}
  });
  if (navigator.permissions && navigator.permissions.query) {
    const orig = navigator.permissions.query.bind(navigator.permissions);
    navigator.permissions.query = (d) => (d && d.name === 'notifications')
      ? Promise.resolve({ state: 'granted', status: 'granted', onchange: null,
                          addEventListener() {}, removeEventListener() {} })
      : orig(d);
  }
})();
"""

/// Hides the Facebook top bar so the window shows only the chats.
let compactCSS = """
div[role="banner"] { display: none !important; }
:root, .__fb-light-mode, .__fb-dark-mode { --header-height: 0px !important; }
"""

func compactJS() -> String {
    let data = (try? JSONEncoder().encode(compactCSS)) ?? Data("\"\"".utf8)
    let css = String(data: data, encoding: .utf8) ?? "\"\""
    return """
    (() => {
      const s = document.createElement('style');
      s.id = '__messenger_compact';
      s.textContent = \(css);
      (document.head || document.documentElement).appendChild(s);
    })();
    """
}

// MARK: - Diagnostic log (~/Library/Logs/Messenger/debug.log)

let logURL: URL = {
    let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Messenger", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("debug.log")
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

struct Profile: Codable {
    var id: String      // "default" (the original sign-in) or a UUID string
    var name: String
}

/// One signed-in account: its own web view and its own website data (cookies).
@MainActor
final class Session {
    let id: String
    var name: String
    let webView: WKWebView
    var unread = 0
    var lastNumberedTitleAt = Date.distantPast
    var lastJSNotificationAt = Date.distantPast
    var pendingFallback: (at: Date, count: Int)?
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
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            dlog("notification permission granted=\(granted) error=\(String(describing: error))")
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

        // Load every account so all of them can send notifications.
        for p in profiles { sessions[p.id] = makeSession(p) }
        let start = sessions[currentProfileId] != nil ? currentProfileId : profiles[0].id
        switchTo(start)

        let t = Timer(timeInterval: 1.0, target: self, selector: #selector(pollTitles), userInfo: nil, repeats: true)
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
        for key in ["pageVisibilityBasedProcessSuppressionEnabled",
                    "hiddenPageDOMTimerThrottlingEnabled",
                    "hiddenPageDOMTimerThrottlingAutoIncreases"] {
            let setter = NSSelectorFromString("_set" + key.prefix(1).uppercased() + key.dropFirst() + ":")
            if config.preferences.responds(to: setter) {
                config.preferences.setValue(false, forKey: key)
            } else {
                dlog("WebKit preference not available: \(key)")
            }
        }
        config.userContentController.add(self, name: "notify")
        config.userContentController.add(self, name: "title")
        config.userContentController.add(self, name: "diag")
        config.userContentController.add(self, name: "bell")
        installUserScripts(config.userContentController)

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = safariUA
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.pageZoom = zoom
        if #available(macOS 13.3, *) { wv.isInspectable = true }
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

    func isUserLooking(at s: Session) -> Bool {
        s === current && NSApp.isActive && window.isVisible && window.isKeyWindow
    }

    func isSessionWebView(_ wv: WKWebView) -> Bool {
        sessions.values.contains { $0.webView === wv }
    }

    /// Finds the account a web view belongs to (popups share their account's data store).
    func session(for wv: WKWebView?) -> Session? {
        guard let wv else { return nil }
        if let s = sessions.values.first(where: { $0.webView === wv }) { return s }
        let store = wv.configuration.websiteDataStore
        return sessions.values.first { $0.webView.configuration.websiteDataStore === store }
    }

    func installUserScripts(_ ucc: WKUserContentController) {
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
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

    func parseCount(_ title: String) -> Int? {
        guard let r = title.range(of: #"^\((\d+)\+?\)"#, options: .regularExpression) else { return nil }
        return Int(String(title[r].filter { $0.isNumber }))
    }

    @objc func pollTitles() {
        let now = Date()
        var changed = false
        for s in sessions.values {
            let old = s.unread
            if let n = parseCount(s.webView.title ?? "") {
                s.lastNumberedTitleAt = now
                s.unread = max(0, n - s.bellCount)   // messages only
            } else if now.timeIntervalSince(s.lastNumberedTitleAt) > 5 {
                // Facebook briefly flashes other titles; only treat "no number" as 0 once it stays that way.
                s.unread = 0
            }
            if s.unread != old {
                changed = true
                dlog("[\(s.name)] unread \(old) → \(s.unread)")
                if s.unread > old, now.timeIntervalSince(s.createdAt) > 20 {   // not the count already there at launch
                    s.pendingFallback = (now, s.unread) }
            }

            // Fallback notification when the count rises but Facebook sent no web notification.
            if let p = s.pendingFallback, now.timeIntervalSince(p.at) >= 2 {
                s.pendingFallback = nil
                if fallbackNotify, !isUserLooking(at: s),
                   now.timeIntervalSince(s.lastJSNotificationAt) > 6, s.unread >= p.count {
                    postNotification(session: s, id: "unread", tag: "unread", title: "Messenger",
                                     body: "有 \(p.count) 則未讀", iconURL: nil)
                }
            }
        }
        if changed {
            let total = sessions.values.reduce(0) { $0 + $1.unread }
            NSApp.dockTile.badgeLabel = total > 0 ? "\(total)" : nil
        }
    }

    // MARK: Notifications from the page

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let s = session(for: message.webView) ?? current else { return }
        switch message.name {
        case "title":
            handleTitle(session: s, title: message.body as? String ?? "")
            return
        case "bell":
            let n = (message.body as? NSNumber)?.intValue ?? 0
            if n != s.bellCount { dlog("[\(s.name)] facebook notifications: \(n)") }
            s.bellCount = n
            return
        case "diag":
            dlog("[\(s.name)] \(message.body)")
            return
        case "notify":
            break
        default:
            return
        }
        guard let d = message.body as? [String: Any] else { return }
        s.lastJSNotificationAt = Date()
        dlog("[\(s.name)] web notification title=\(d["title"] ?? "") looking=\(isUserLooking(at: s))")
        if isUserLooking(at: s) { return }
        let icon = (d["icon"] as? String).flatMap { URL(string: $0) }
        postNotification(session: s,
                         id: d["id"] as? String ?? UUID().uuidString,
                         tag: d["tag"] as? String ?? "",
                         title: d["title"] as? String ?? "Messenger",
                         body: d["body"] as? String ?? "",
                         iconURL: icon)
    }

    /// Facebook alternates the tab title with e.g. "王小明 傳送了訊息給你" when a message arrives
    /// in the background; that text becomes a notification when no web notification came.
    func handleTitle(session s: Session, title: String) {
        guard title != s.lastTitle else { return }
        s.lastTitle = title
        dlog("[\(s.name)] title: \(title)")
        let text = title.replacingOccurrences(of: #"^\(\d+\+?\)\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        if text.isEmpty || lower.contains("facebook") || lower.contains("messenger")
            || text.hasSuffix("...") || text.hasSuffix("…") { return }   // e.g. "Redirecting..."

        let now = Date()
        s.alertedTexts = s.alertedTexts.filter { now.timeIntervalSince($0.value) < 60 }
        guard fallbackNotify, s.alertedTexts[text] == nil, !isUserLooking(at: s),
              now.timeIntervalSince(s.lastJSNotificationAt) > 6 else { return }
        s.alertedTexts[text] = now
        s.lastJSNotificationAt = now      // the unread-count fallback need not repeat it
        s.pendingFallback = nil
        postNotification(session: s, id: UUID().uuidString, tag: "title", title: "Messenger",
                         body: text, iconURL: nil)
    }

    func postNotification(session s: Session, id: String, tag: String, title: String, body: String, iconURL: URL?) {
        dlog("[\(s.name)] posting notification: \(title) — \(body)")
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? "Messenger" : title
        if profiles.count > 1 { content.subtitle = s.name }   // which account it came to
        content.body = body
        content.sound = .default
        content.userInfo = ["jsId": id, "profile": s.id]
        content.threadIdentifier = s.id + "|" + tag
        let identifier = s.id + "|" + (tag.isEmpty ? id : tag)   // same tag replaces the older banner

        guard let iconURL, ["http", "https"].contains(iconURL.scheme ?? "") else {
            Self.deliver(identifier: identifier, content: content)
            return
        }
        // Attach the sender's avatar if it downloads; otherwise send without it.
        URLSession.shared.downloadTask(with: iconURL) { tmp, response, _ in
            if let tmp {
                let ext = (response?.mimeType == "image/png") ? "png" : "jpg"
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
                if (try? FileManager.default.moveItem(at: tmp, to: dest)) != nil,
                   let att = try? UNNotificationAttachment(identifier: "avatar", url: dest) {
                    content.attachments = [att]
                }
            }
            AppDelegate.deliver(identifier: identifier, content: content)
        }.resume()
    }

    nonisolated static func deliver(identifier: String, content: UNNotificationContent) {
        let req = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { error in
            dlog(error == nil ? "delivered \(identifier)" : "delivery FAILED \(identifier): \(error!)")
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let jsId = (info["jsId"] as? String) ?? ""
        let profileId = (info["profile"] as? String) ?? ""
        Task { @MainActor in
            if !profileId.isEmpty, profileId != self.current.id, self.sessions[profileId] != nil {
                self.switchTo(profileId)
            } else {
                self.showMain()
            }
            let safe = jsId.filter { $0.isLetter || $0.isNumber }
            if !safe.isEmpty {
                // Lets Facebook open the right conversation, as it would in a browser.
                self.current.webView.evaluateJavaScript(
                    "window.__nativeNotificationClicked && window.__nativeNotificationClicked('\(safe)')",
                    completionHandler: nil)
            }
        }
        completionHandler()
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
        let host = origin.host.lowercased()
        let ok = host == "facebook.com" || host.hasSuffix(".facebook.com") || host.hasSuffix(".messenger.com")
        decisionHandler(ok ? .grant : .deny)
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

    @objc func renameAccount() {
        guard let name = prompt(title: "重新命名帳號", message: "", defaultValue: current.name) else { return }
        var list = profiles
        if let i = list.firstIndex(where: { $0.id == current.id }) { list[i].name = name }
        profiles = list
        current.name = name
        updateWindowTitle()
        rebuildAccountsMenu()
    }

    @objc func signOutAccount() {
        guard confirm("登出「\(current.name)」？",
                      "會清除這個帳號在 App 裡的登入資料，之後可以在視窗裡重新登入（也可以換成別的 Facebook 帳號）。",
                      button: "登出") else { return }
        let s = current!
        s.webView.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
            Task { @MainActor in s.webView.load(URLRequest(url: messagesURL)) }
        }
    }

    @objc func removeAccount() {
        guard profiles.count > 1 else {
            NSAlert(error: NSError(domain: "Messenger", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "至少要保留一個帳號。想換帳號的話請用「登出目前帳號」。"])).runModal()
            return
        }
        guard confirm("移除「\(current.name)」？",
                      "會從 App 移除這個帳號並刪除它在 App 裡的登入資料，不會影響你的 Facebook 帳號本身。",
                      button: "移除") else { return }
        let s = current!
        let store = s.webView.configuration.websiteDataStore
        for w in popupWindows {
            if let wv = w.contentView as? WKWebView, wv.configuration.websiteDataStore === store { w.close() }
        }
        profiles = profiles.filter { $0.id != s.id }
        sessions[s.id] = nil
        switchTo(profiles[0].id)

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
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "精簡介面（隱藏 Facebook 頂部列）", action: #selector(toggleCompact), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "未讀數增加時補發通知", action: #selector(toggleFallback), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "傳送測試通知", action: #selector(testNotification), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "打開診斷紀錄", action: #selector(openLog), keyEquivalent: "").target = self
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
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === accountsMenu { rebuildAccountsMenu() }   // refresh unread counts when opened
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleCompact) {
            menuItem.state = compact ? .on : .off
        } else if menuItem.action == #selector(toggleFallback) {
            menuItem.state = fallbackNotify ? .on : .off
        } else if menuItem.action == #selector(removeAccount) {
            return profiles.count > 1
        }
        return true
    }

    @objc func toggleCompact() {
        compact.toggle()
        for s in sessions.values {
            installUserScripts(s.webView.configuration.userContentController)
            s.webView.reload()
        }
    }

    @objc func toggleFallback() { fallbackNotify.toggle() }

    @objc func testNotification() {
        postNotification(session: current, id: UUID().uuidString, tag: "", title: "Messenger",
                         body: "通知運作正常 ✓", iconURL: nil)
    }

    @objc func openLog() {
        if !FileManager.default.fileExists(atPath: logURL.path) { try? Data().write(to: logURL) }
        NSWorkspace.shared.open(logURL)
    }

    @objc func reloadPage() { current.webView.reload() }
    @objc func goHome() { current.webView.load(URLRequest(url: messagesURL)); showMain() }
    @objc func showMainAction() { showMain() }

    @objc func zoomIn() { setZoom(min(zoom + 0.1, 2.0)) }
    @objc func zoomOut() { setZoom(max(zoom - 0.1, 0.6)) }
    @objc func zoomReset() { setZoom(1.0) }
    func setZoom(_ z: Double) {
        zoom = z
        for s in sessions.values { s.webView.pageZoom = z }
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
