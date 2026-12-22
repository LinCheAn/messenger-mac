import Cocoa
import WebKit

// Holds the focus while a bubble opens. If the panel picked the web view itself, WebKit would
// focus the page's first control, which is one of Messenger's hidden "skip to" buttons.
private final class BubbleSurface: NSView {
    override var acceptsFirstResponder: Bool { true }
}

// Borderless panels need explicit keyboard focus for the WebKit composer.
final class BubblePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    func present() {
        if NSApp.isActive { makeKeyAndOrderFront(nil) }
        else { orderFrontRegardless() }
    }
    override func performClose(_ sender: Any?) { close() }

    init() {
        super.init(contentRect: NSMakeRect(0, 0, 560, 630), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        let surface = BubbleSurface(frame: NSRect(origin: .zero, size: frame.size))
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        surface.layer?.cornerRadius = 16
        surface.layer?.cornerCurve = .continuous
        surface.layer?.masksToBounds = true
        contentView = surface
        initialFirstResponder = surface
    }
}

// A grid or a search box can appear at the thread URL before the chat mounts.
private let readyProbeJS = """
(() => {
  const shown = el => { const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden'; };
  const outside = el => !el.closest('[role=banner],[role=dialog],[role=search],[role=grid],[aria-hidden=true]');
  const composer = m => [...m.querySelectorAll('[contenteditable]')].some(el =>
    el.isContentEditable && shown(el) && outside(el) &&
    !/search|搜尋/i.test((el.getAttribute('aria-label') || '') + (el.getAttribute('placeholder') || '')));
  const log = m => [...m.querySelectorAll('[role=log]')].some(el =>
    shown(el) && outside(el) && el.innerText.trim().length > 0);
  const chat = [...document.querySelectorAll('main,[role=main]')].find(m => shown(m) && (composer(m) || log(m)));
  return window.__mmBubbleReady?.(chat) ? location.href : '';
})()
"""

// At most one unassigned page per key (a session that has heads).
@MainActor
final class SparePages {
    private var pages = [ObjectIdentifier: BubblePage]()
    var count: Int { pages.count }

    /// With a chat to park on, Messenger itself is loaded and later chats only need a switch.
    func prepare(_ key: AnyObject, store: WKWebsiteDataStore, park: URL? = nil,
                 setup: (BubblePage) -> Void = { _ in }) {
        let id = ObjectIdentifier(key)
        let page = pages[id] ?? BubblePage.spare(store: store)
        pages[id] = page
        guard let park, page.target == nil else { return }
        setup(page)
        page.adopt(park)
        page.start()
        page.warm()
    }

    func take(_ key: AnyObject, store: WKWebsiteDataStore) -> BubblePage? {
        guard let page = pages.removeValue(forKey: ObjectIdentifier(key)), page.store === store else { return nil }
        return page
    }

    func discard(_ key: AnyObject) {
        pages.removeValue(forKey: ObjectIdentifier(key))?.web.stopLoading()
    }
}

// One page per opened head. Detaching it preserves the document and unsent draft.
@MainActor
final class BubblePage {
    let web: WKWebView
    private(set) var target: URL?
    private(set) var ready = false
    private(set) var needsWideLayout = false
    // Set from the start of a switch until the new chat is confirmed on screen.
    private var switchStart: ContinuousClock.Instant?
    private var clicked = false
    private var switchable = false
    /// Replaced by tests, which must not reach the network.
    lazy var load: (URL) -> Void = { [unowned web] in web.load(URLRequest(url: $0)) }
    private var generation = 0
    private var deadline: Task<Void, Never>?
    private var probe: Task<Void, Never>?

    init(store: WKWebsiteDataStore, target: URL? = nil) {
        self.target = target
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.userContentController.addUserScript(WKUserScript(source: compactJS() + "\n" + bubbleLayoutJS + "\n" + chatSwitchJS,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        web = WKWebView(frame: NSMakeRect(0,0,560,580), configuration: config)
        web.pageZoom = 1.0
        web.alphaValue = 0
    }

    // Warms the WebContent process locally; nothing remote loads until a head is pinned or clicked.
    static func spare(store: WKWebsiteDataStore) -> BubblePage {
        let page = BubblePage(store: store)
        page.web.loadHTMLString("", baseURL: nil)
        return page
    }

    var store: WKWebsiteDataStore { web.configuration.websiteDataStore }

    /// Only a page showing its own confirmed chat may move to another one.
    var canSwitch: Bool { ready && matches && switchStart == nil }

    func adopt(_ url: URL) {
        endPresentation()
        switchable = canSwitch
        switchStart = nil
        target = url
        ready = false
        // The same Messenger page keeps needing the same layout.
        if !switchable { needsWideLayout = false }
        web.alphaValue = 0
    }

    func start() {
        guard let target else { return }
        guard switchable else { fullLoad(); return }
        switchable = false
        let begin = ContinuousClock.now
        switchStart = begin
        clicked = false
        Task { [weak self] in
            let result = await self?.callSwitch("go", target.lastPathComponent) as? String
            guard let self, self.switchStart == begin else { return }
            switch result {
            case "clicked": self.clicked = true
            case "same": self.switchStart = nil
            default: self.fullLoad()
            }
        }
    }

    private func fullLoad() {
        switchStart = nil
        if let target { load(target) }
    }

    private func callSwitch(_ name: String, _ id: String) async -> Any? {
        try? await web.callAsyncJavaScript("return window.__mmSwitch?.\(name)(id)",
                                           arguments: ["id": id], in: nil, contentWorld: .page)
    }

    /// False when the page holds unsent input, or does not answer in time.
    func isClean() async -> Bool {
        await withCheckedContinuation { done in
            var pending: CheckedContinuation<Bool, Never>? = done
            let answer: (Bool) -> Void = { pending?.resume(returning: $0); pending = nil }
            Task { answer(await callSwitch("clean", "") as? Bool == true) }
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                answer(false)
            }
        }
    }

    var matches: Bool {
        guard let target else { return false }
        return Policy.reading(target, page: web.url, focused: true)
    }

    // The deadline is independent of the WebKit process: a stalled probe must not block
    // recovery. Timeouts only offer retry; probing continues so a late load still reveals.
    func beginPresentation(widen: @escaping () -> Void, finish: @escaping (Bool) -> Void) {
        endPresentation()
        if ready && !matches { ready = false; web.alphaValue = 0 }
        if ready { finish(true); return }
        let id = generation
        deadline = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(2))
                guard let self, self.generation == id, !self.ready else { return }
                self.needsWideLayout = true
                widen()
                try await Task.sleep(for: .seconds(3))
                guard self.generation == id, !self.ready else { return }
                finish(false)
            } catch { return }
        }
        poll(for: .seconds(120)) { if $0 { finish(true) } }
    }

    // Loads a detached page to readiness. WebKit slows timers in hidden pages enough to stall
    // the load, so lift that only until the chat is ready, opened or out of time.
    func warm() {
        endPresentation()
        guard !ready else { return }
        // Messenger shows only the list at the narrow width, so a hidden page would never get ready.
        needsWideLayout = true
        web.setFrameSize(NSSize(width: 780, height: web.frame.height))
        setTimerThrottling(false)
        poll(for: .seconds(30)) { [weak self] _ in self?.setTimerThrottling(true) }
    }

    private func setTimerThrottling(_ enabled: Bool) {
        let prefs = web.configuration.preferences
        guard prefs.responds(to: NSSelectorFromString("_setHiddenPageDOMTimerThrottlingEnabled:")) else { return }
        prefs.setValue(enabled, forKey: "hiddenPageDOMTimerThrottlingEnabled")
    }

    private func poll(for limit: Duration, done: @escaping (Bool) -> Void) {
        let id = generation
        probe = Task { [weak self] in
            let begin = ContinuousClock.now
            while true {
                guard let page = self, page.generation == id, !page.ready else { return }
                // Switches took under 0.7 s when measured; past this, load the chat the slow way.
                if let begin = page.switchStart, .now - begin > .milliseconds(1500) { page.fullLoad() }
                if await page.revealIfReady() {
                    if page.generation == id { done(true) }
                    return
                }
                let elapsed = ContinuousClock.now - begin
                if elapsed > limit {
                    if page.generation == id { done(false) }
                    return
                }
                let delay = elapsed < .seconds(1) ? 40 : elapsed < .seconds(5) ? 120 : 400
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            }
        }
    }

    func endPresentation() {
        generation += 1
        deadline?.cancel()
        probe?.cancel()
        deadline = nil
        probe = nil
        setTimerThrottling(true)
    }

    func revealIfReady() async -> Bool {
        guard let target, matches, let before = web.url else { return false }
        if ready { return true }
        let id = generation
        if let begin = switchStart {
            guard clicked else { return false }
            let result = await callSwitch("arrived", target.lastPathComponent) as? String
            guard generation == id, switchStart == begin else { return false }
            // Before Messenger takes over its links, a click loads the page; do not load it twice.
            if result == "reloaded" { switchStart = nil }
            else if result != "switched" { return false }
        }
        let reply = (try? await web.evaluateJavaScript(readyProbeJS)) as? String ?? ""
        // Discard results from an ended presentation or a document that navigated meanwhile.
        guard generation == id, !ready, self.target == target, web.url == before, matches else { return ready }
        guard let shown = URL(string: reply),
              Policy.reading(target, page: shown, focused: true) else { return false }
        ready = true
        switchStart = nil
        web.alphaValue = 1
        return true
    }
}
