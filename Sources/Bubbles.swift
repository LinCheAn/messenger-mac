import Cocoa
import WebKit

@MainActor
private func floatingPanel(_ size: NSSize) -> NSPanel {
    let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    return panel
}

private final class Head: NSView {
    unowned let owner: ChatBubbles
    let session: Session
    let url: URL
    var name = ""
    var multipleAvatars = false
    var page: BubblePage?
    var pinned = false
    var unread = false
    var preview: NSPanel?
    var previewID: UUID?

    func dismissPreview() {
        preview?.orderOut(nil)
        preview = nil
        previewID = nil
    }

    @objc func openPreview() { owner.toggle(self) }
    var photos: [NSImage] = []
    var sources: [URL] = []
    private var start = NSPoint.zero
    private var dragging = false

    init(_ owner: ChatBubbles, _ session: Session, _ url: URL) {
        self.owner = owner
        self.session = session
        self.url = url
        super.init(frame: NSMakeRect(0, 0, 56, 56))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 3, dy: 3)
        let circle = NSBezierPath(ovalIn: rect)
        NSColor.systemBlue.setFill()
        circle.fill()
        NSGraphicsContext.saveGraphicsState()
        circle.addClip()
        if !owner.hidden && sources.count == 2 {
            if photos.count == 2 {
                for (image, frame) in zip(photos, [NSMakeRect(5, 19, 32, 32), NSMakeRect(19, 5, 32, 32)]) {
                    let mask = NSBezierPath(ovalIn: frame)
                    NSGraphicsContext.saveGraphicsState()
                    mask.addClip()
                    image.draw(in: frame)
                    NSGraphicsContext.restoreGraphicsState()
                    NSColor.white.setStroke()
                    mask.lineWidth = 2
                    mask.stroke()
                }
            } else {
                ("👥" as NSString).draw(at: NSPoint(x: 14, y: 13), withAttributes: [.font: NSFont.systemFont(ofSize: 25)])
            }
        } else if let photo = photos.first, !owner.hidden {
            photo.draw(in: rect)
        } else {
            let text = (owner.hidden || name.isEmpty ? "✉" : String(name.prefix(1))) as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white]
            let size = text.size(withAttributes: attrs)
            text.draw(at: NSPoint(x: 28-size.width/2, y: 28-size.height/2), withAttributes: attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.setStroke()
        circle.lineWidth = 2
        circle.stroke()
        if unread {
            let dot = NSBezierPath(ovalIn: NSMakeRect(39, 39, 14, 14))
            NSColor.systemRed.setFill()
            dot.fill()
            dot.lineWidth = 2
            dot.stroke()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        start = NSEvent.mouseLocation
        dragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        guard dragging || hypot(p.x-start.x, p.y-start.y) > 4 else { return }
        dragging = true
        owner.drag(self, p)
    }
    override func mouseUp(with event: NSEvent) {
        if dragging { owner.drop(self) } else { owner.toggle(self) }
    }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        if owner.isOpen(self) {
            menu.addItem(withTitle: "收合聊天室", action: #selector(fold), keyEquivalent: "").target = self
            menu.addItem(withTitle: "在主視窗開啟", action: #selector(ChatBubbles.openMain), keyEquivalent: "").target = owner
            menu.addItem(withTitle: "重新載入", action: #selector(ChatBubbles.reloadChat), keyEquivalent: "").target = owner
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "移除泡泡", action: #selector(dismissHead), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func fold() { if owner.isOpen(self) { owner.toggle(self) } }
    @objc private func dismissHead() { owner.remove(self) }
}

@MainActor
final class ChatBubbles: NSObject {
    private unowned let app: AppDelegate
    private var heads = [Head]()
    private let rail = floatingPanel(NSMakeSize(56, 56))
    private let trash = floatingPanel(NSMakeSize(64, 64))
    private var left = false
    private var top: CGFloat?
    private var screen: NSScreen? = NSScreen.main
    private var chat: NSPanel?
    private var active: Head?
    private let spares = SparePages()
    fileprivate var hidden: Bool { app.previewMode == .hidden }
    var previewEnabled: Bool {
        get { app.defaults.bool(forKey: "bubblePreview") }
        set {
            app.defaults.set(newValue, forKey: "bubblePreview")
            if !newValue { dismissPreviews() }
        }
    }

    func dismissPreviews() { heads.forEach { $0.dismissPreview() } }

    func showPreview(_ session: Session, target: URL?, text: (title: String, body: String),
                     id: UUID?, update: Bool) -> Bool {
        guard previewEnabled, rail.isVisible, let frame = screen?.visibleFrame,
              let h = heads.first(where: {
                  Policy.matchesCollapsedBubble(target, bubble: $0.url,
                                                sameSession: $0.session === session, expanded: $0 === active)
              }) else { return false }
        if update && (id == nil || h.previewID != id) { return false }
        h.dismissPreview()
        let lines = app.previewMode.bubbleLines(text, name: h.name, multipleAvatars: h.multipleAvatars)
        let compact = lines.count == 1
        let size = NSSize(width: min(300, frame.width - 88), height: compact ? 40 : 56)
        let panel = floatingPanel(size)
        let bounds = NSRect(origin: .zero, size: size)
        let card = NSView(frame: bounds)
        card.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = .clear
            glass.appearance = NSAppearance(named: .aqua)
            // A light tint keeps dark text readable even over dark windows.
            card.wantsLayer = true
            card.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.46).cgColor
            card.layer?.cornerRadius = 22
            card.layer?.cornerCurve = .continuous
            glass.cornerRadius = 22
            #if compiler(>=6.4)
            if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
            #endif
            glass.contentView = card
            panel.contentView = glass
        } else {
            let blur = NSVisualEffectView(frame: bounds)
            blur.material = .popover
            blur.state = .active
            blur.blendingMode = .behindWindow
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 22
            blur.layer?.cornerCurve = .continuous
            blur.layer?.masksToBounds = true
            blur.addSubview(card)
            panel.contentView = blur
        }
        panel.hasShadow = false
        for (i, value) in lines.enumerated() {
            let label = NSTextField(labelWithString: value)
            label.font = !compact && i == 0 ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: 13)
            if #available(macOS 26.0, *) { label.textColor = NSColor(white: 0.08, alpha: 1) }
            label.lineBreakMode = .byTruncatingTail
            label.frame = NSMakeRect(18, compact ? 11 : (i == 0 ? 29 : 9), size.width - 36, 18)
            card.addSubview(label)
        }
        let button = NSButton(title: "", target: h, action: #selector(Head.openPreview))
        button.frame = card.bounds
        button.isBordered = false
        button.setAccessibilityLabel(lines.joined(separator: " "))
        card.addSubview(button)
        h.preview = panel
        h.previewID = id
        positionPreview(h)
        panel.orderFrontRegardless()
        Task { @MainActor [weak h, weak panel] in
            try? await Task.sleep(for: .seconds(5))
            if let panel, h?.preview === panel { h?.dismissPreview() }
        }
        return true
    }

    private func positionPreview(_ head: Head) {
        guard let panel = head.preview else { return }
        let x = left ? rail.frame.maxX + 8 : rail.frame.minX - panel.frame.width - 8
        panel.setFrameOrigin(NSPoint(x: x, y: rail.frame.minY + head.frame.midY - panel.frame.height / 2))
    }

    var mode: BubbleMode {
        didSet {
            app.defaults.set(mode.rawValue, forKey: "bubbleMode")
            for h in heads where mode == .off || (mode == .pinned && !h.pinned) { remove(h) }
        }
    }

    init(_ app: AppDelegate) {
        self.app = app
        mode = BubbleMode(rawValue: app.defaults.integer(forKey: "bubbleMode")) ?? .off
        super.init()
        trash.ignoresMouseEvents = true
        trash.contentView = NSImageView(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "移除")!)
        (trash.contentView as? NSImageView)?.imageScaling = .scaleProportionallyUpOrDown
        (trash.contentView as? NSImageView)?.contentTintColor = .systemRed
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func screenChanged() {
        screen = NSScreen.main
        top = nil
        layout()
    }

    func pin(_ session: Session) {
        guard let url = Policy.conversation(session.webView.url?.absoluteString) else {
            let alert = NSAlert()
            alert.messageText = "請先開啟要釘選的聊天室"
            alert.runModal()
            return
        }
        let js = """
        (() => {
          const a = [...document.links].find(a => a.pathname.split('/').filter(Boolean).pop() === '\(url.lastPathComponent)' && a.pathname.startsWith('/messages/'));
          const r = a?.closest('[role=row],[role=listitem]') || a;
          return {name:r?.querySelector('span[dir=auto],strong,bdi')?.textContent || '',
                  ...\(bubblePortraitJS)(r)};
        })()
        """
        session.webView.evaluateJavaScript(js) { [weak self] value, _ in
            self?.receive(session, url, value as? [String:String] ?? [:], pin: true)
        }
    }

    func expandedChat(for session: Session) -> URL? {
        guard let active, active.session === session, let chat,
              chat.isVisible, !chat.isMiniaturized else { return nil }
        return active.url
    }

    func markRead(_ session: Session, _ url: URL) {
        for h in heads where h.session === session && h.url.lastPathComponent == url.lastPathComponent {
            // A background sidebar refresh can clear unread before the preview expires.
            if Policy.reading(url, page: session.webView.url, focused: app.isUserLooking(at: session)) {
                h.dismissPreview()
            }
            h.unread = false
            h.needsDisplay = true
        }
    }

    func receive(_ s: Session, _ url: URL, _ row: [String:String], pin: Bool = false) {
        guard mode != .off, !s.signingOut, app.sessions[s.id] === s else { return }
        let existing = heads.first { $0.session === s && $0.url.lastPathComponent == url.lastPathComponent }
        guard mode.accepts(pin: pin, alreadyPinned: existing?.pinned == true) else { return }
        let reading = Policy.reading(url, page: s.webView.url, focused: app.isUserLooking(at: s))
        if !pin && reading { markRead(s, url); refresh(); return }
        let h = existing ?? Head(self, s, url)
        if existing == nil {
            if heads.count >= 5 {
                guard let victim = heads.first(where: { !$0.pinned && $0 !== active }) else {
                    if pin {
                        let alert = NSAlert()
                        alert.messageText = "請先右鍵移除一個泡泡"
                        alert.runModal()
                    }
                    return
                }
                remove(victim)
            }
            heads.append(h)
            rail.contentView?.addSubview(h)
            prepareSpare(s)
        }
        if row["secondAvatar"]?.isEmpty == false { h.multipleAvatars = true }
        h.pinned = h.pinned || pin
        h.unread = !pin && !(active === h && chat?.isKeyWindow == true)
        if let name = row["name"], !name.isEmpty { h.name = name }
        refresh()
        layout()
        let urls = ["avatar", "secondAvatar"].compactMap { row[$0].flatMap(URL.init(string:)) }.filter(Policy.avatar)
        guard !hidden, !urls.isEmpty, urls != h.sources || h.photos.count != urls.count else { return }
        h.sources = urls
        h.photos = []
        Task { [weak h] in
            var photos = [NSImage]()
            for url in urls {
                guard let data = await Avatar.imageData(url), let image = NSImage(data: data) else { return }
                photos.append(image)
            }
            guard let h, h.sources == urls, !hidden else { return }
            h.photos = photos
            h.needsDisplay = true
        }
    }

    func refresh() {
        for h in heads {
            h.toolTip = hidden ? "Messenger" : h.session.name + " · " + (h.name.isEmpty ? "聊天室" : h.name)
            h.needsDisplay = true
        }
        chat?.title = active?.toolTip ?? "Messenger"
    }

    func removeAccount(_ id: String) {
        for h in heads where h.session.id == id { remove(h) }
    }

    fileprivate func remove(_ h: Head) {
        if active === h { collapse() }
        h.dismissPreview()
        heads.removeAll { $0 === h }
        h.removeFromSuperview()
        if !heads.contains(where: { $0.session === h.session }) { spares.discard(h.session) }
        layout()
    }

    private func prepareSpare(_ s: Session) {
        guard !s.signingOut, app.sessions[s.id] === s,
              heads.contains(where: { $0.session === s && $0.page == nil }) else { return }
        spares.prepare(s, store: s.webView.configuration.websiteDataStore)
    }

    private func takeSpare(_ s: Session) -> BubblePage? {
        let page = spares.take(s, store: s.webView.configuration.websiteDataStore)
        // Replace it off the click path so the next first open is warm too.
        Task { @MainActor [weak self, weak s] in
            try? await Task.sleep(for: .milliseconds(1500))
            if let self, let s { self.prepareSpare(s) }
        }
        return page
    }

    private func layout() {
        guard !heads.isEmpty, let f = screen?.visibleFrame else { rail.orderOut(nil); return }
        let height = CGFloat(heads.count) * 60
        let y = max(f.minY, min(f.maxY, top ?? f.midY + 90) - height)
        rail.setFrame(NSMakeRect(left ? f.minX + 8 : f.maxX - 64, y, 56, height), display: true)
        for (i,h) in heads.enumerated() {
            h.setFrameOrigin(NSPoint(x: 0, y: height - CGFloat(i+1)*60 + 2))
            positionPreview(h)
        }
        rail.orderFrontRegardless()
        if let chat {
            let width = min(active?.page?.needsWideLayout == true ? 780 : 560, f.width-88)
            let height = min(630, f.height-16)
            let x = left ? rail.frame.maxX+8 : rail.frame.minX-width-8
            chat.setFrame(NSMakeRect(x, max(f.minY, min(y, f.maxY-height)), width, height), display: true)
        }
    }

    fileprivate func drag(_ h: Head, _ p: NSPoint) {
        screen = NSScreen.screens.first { $0.frame.contains(p) } ?? screen
        guard let f = screen?.visibleFrame else { return }
        dismissPreviews()
        rail.setFrameOrigin(NSPoint(x: p.x-28, y: p.y-h.frame.midY))
        trash.setFrameOrigin(NSPoint(x: f.midX-32, y: f.minY+18))
        trash.orderFrontRegardless()
    }

    fileprivate func drop(_ h: Head) {
        trash.orderOut(nil)
        let p = NSEvent.mouseLocation
        if trash.frame.insetBy(dx: -14, dy: -14).contains(p) { remove(h); return }
        left = p.x < (screen?.visibleFrame.midX ?? 0)
        top = rail.frame.maxY
        layout()
    }

    fileprivate func isOpen(_ h: Head) -> Bool { active === h }

    private var bubbleZoom: Double {
        app.defaults.object(forKey: "bubbleZoom") as? Double ?? 1
    }

    func adjustZoom(_ delta: Double) -> Bool {
        guard chat?.isKeyWindow == true else { return false }
        let zoom = delta == 0 ? 1 : (min(2, max(0.6, bubbleZoom + delta)) * 10).rounded() / 10
        app.defaults.set(zoom, forKey: "bubbleZoom")
        for h in heads { h.page?.web.pageZoom = zoom }
        return true
    }

    private func collapse() {
        active?.page?.endPresentation()
        active?.page?.web.removeFromSuperview()
        if let chat {
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: chat)
            chat.orderOut(nil)
        }
        chat = nil
        active = nil
    }

    fileprivate func toggle(_ h: Head) {
        h.dismissPreview()
        let same = active === h
        collapse()
        if same { return }
        if let page = h.page, !page.matches && !page.web.isLoading { h.page = nil }
        let fresh = h.page == nil
        let page = h.page ?? takeSpare(h.session)
            ?? BubblePage(store: h.session.webView.configuration.websiteDataStore)
        if fresh { page.adopt(h.url) }
        h.page = page
        let web = page.web
        web.customUserAgent = safariUA
        web.navigationDelegate = app
        web.uiDelegate = app
        web.pageZoom = bubbleZoom
        // Start the thread itself before building any UI.
        if fresh { page.start() }
        let panel = BubblePanel()
        guard let container = panel.contentView else { return }
        let status = NSTextField(labelWithString: "正在載入對話…")
        status.textColor = .secondaryLabelColor
        status.isHidden = page.ready && page.matches
        let retry = NSButton(title: "重新載入", target: self, action: #selector(reloadChat))
        let open = NSButton(title: "在主視窗開啟", target: self, action: #selector(openMain))
        let actions = NSStackView(views: [retry, open])
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.isHidden = true
        container.addSubview(actions)
        container.addSubview(status)
        container.addSubview(web)
        web.translatesAutoresizingMaskIntoConstraints = false
        status.translatesAutoresizingMaskIntoConstraints = false
        let fullHeight = web.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        NSLayoutConstraint.activate([
            actions.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            actions.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            status.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            status.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            web.topAnchor.constraint(equalTo: container.topAnchor),
            web.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            fullHeight
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(closed(_:)),
            name: NSWindow.willCloseNotification, object: panel)
        active = h
        chat = panel
        h.unread = false
        refresh()
        layout()
        panel.present()
        let finish: (Bool) -> Void = { [weak self, weak panel, weak page, weak h] detected in
            guard let self, let panel, panel === self.chat, let page, let h,
                  self.active === h, h.page === page else { return }
            status.isHidden = detected
            actions.isHidden = detected
            fullHeight.constant = detected ? 0 : -44
            if detected {
                panel.makeFirstResponder(page.web)
            } else {
                status.stringValue = "尚未連上這個聊天室，請重試或在主視窗開啟。"
            }
        }
        page.beginPresentation(widen: { [weak self] in self?.layout() }, finish: finish)
    }

    @objc fileprivate func reloadChat() {
        guard let h = active else { return }
        collapse()
        h.page = nil
        toggle(h)
    }

    @objc fileprivate func openMain() {
        guard let h = active else { return }
        collapse()
        app.switchTo(h.session.id)
        if !Policy.reading(h.url, page: h.session.webView.url, focused: true) {
            h.session.webView.load(URLRequest(url: h.url))
        }
    }

    @objc private func closed(_ note: Notification) {
        if note.object as? NSPanel === chat { collapse() }
    }
}
