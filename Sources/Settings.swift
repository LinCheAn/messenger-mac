// In-app settings: a gear button and account switcher in the window's title bar,
// and a Settings window (⌘,) with "一般" and "帳號" tabs.

import Cocoa
import UserNotifications

// MARK: - Title bar controls

@MainActor
final class TitlebarControls: NSTitlebarAccessoryViewController {
    unowned let app: AppDelegate
    let pin = NSButton(image: NSImage(systemSymbolName: "pin", accessibilityDescription: "釘選聊天室泡泡")!,
                       target: nil, action: nil)
    let accountPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    init(app: AppDelegate) {
        self.app = app
        super.init(nibName: nil, bundle: nil)
        layoutAttribute = .trailing
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        accountPopup.controlSize = .small
        accountPopup.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        accountPopup.target = self
        accountPopup.action = #selector(pickAccount)
        accountPopup.toolTip = "切換帳號"
        accountPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true

        let gear = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "設定")!,
                            target: app, action: #selector(AppDelegate.openSettings))
        gear.isBordered = false
        gear.toolTip = "設定（⌘,）"

        let sidebar = NSButton(image: NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "切換聊天室資訊欄")!,
                               target: app, action: #selector(AppDelegate.toggleChatInfo))
        sidebar.isBordered = false
        sidebar.toolTip = "顯示或隱藏聊天室資訊欄"

        pin.target = app
        pin.action = #selector(AppDelegate.pinChat)
        pin.isBordered = false
        pin.toolTip = "釘選目前聊天室為懸浮泡泡"
        let stack = NSStackView(views: [accountPopup, pin, sidebar, gear])
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        view = container
        refresh()
    }

    func refresh() {
        guard isViewLoaded else { return }
        pin.isHidden = app.bubbles.mode == .off
        accountPopup.removeAllItems()
        let menu = accountPopup.menu!
        for p in app.profiles {
            let n = app.sessions[p.id]?.unread ?? 0
            let item = NSMenuItem(title: n > 0 ? "\(p.name)（\(n)）" : p.name, action: nil, keyEquivalent: "")
            item.representedObject = p.id
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let add = NSMenuItem(title: "新增帳號…", action: nil, keyEquivalent: "")
        add.representedObject = "#add"
        menu.addItem(add)
        let manage = NSMenuItem(title: "管理帳號…", action: nil, keyEquivalent: "")
        manage.representedObject = "#manage"
        menu.addItem(manage)
        selectCurrent()
        let size = view.fittingSize
        view.frame.size = NSSize(width: size.width, height: max(size.height, 28))
    }

    func selectCurrent() {
        if let i = accountPopup.itemArray.firstIndex(where: { $0.representedObject as? String == app.current?.id }) {
            accountPopup.selectItem(at: i)
        }
    }

    @objc func pickAccount() {
        let id = accountPopup.selectedItem?.representedObject as? String ?? ""
        selectCurrent()
        switch id {
        case "#add": app.addAccount()
        case "#manage": app.showSettings(tab: 1)
        default: app.switchTo(id)
        }
    }
}

// MARK: - Settings window

@MainActor
final class SettingsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    unowned let app: AppDelegate
    let tabs = NSTabViewController()

    // 一般
    let compactBox = NSButton(checkboxWithTitle: "精簡介面（隱藏 Facebook 頂部列）", target: nil, action: nil)
    let zoomSlider = NSSlider(value: 1, minValue: 0.6, maxValue: 2.0, target: nil, action: nil)
    let zoomLabel = NSTextField(labelWithString: "100%")
    let fallbackBox = NSButton(checkboxWithTitle: "依聊天列表與未讀數補發通知", target: nil, action: nil)
    let bubblePreviewBox = NSButton(checkboxWithTitle: "收合時在泡泡旁預覽新訊息，取代系統通知", target: nil, action: nil)
    let bubblePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let previewPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let permissionLabel = NSTextField(labelWithString: "檢查中…")

    // 帳號
    let table = NSTableView()
    let removeButton = NSButton(title: "移除…", target: nil, action: nil)
    let renameButton = NSButton(title: "重新命名…", target: nil, action: nil)
    let signOutButton = NSButton(title: "登出…", target: nil, action: nil)
    let primaryButton = NSButton(title: "設為主要帳號", target: nil, action: nil)
    let switchButton = NSButton(title: "切換到此帳號", target: nil, action: nil)

    init(app: AppDelegate) {
        self.app = app
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 380),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        super.init(window: window)

        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(item(general(), "一般", "gearshape"))
        tabs.addTabViewItem(item(accounts(), "帳號", "person.2"))
        window.contentViewController = tabs
        window.delegate = self
        window.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func item(_ view: NSView, _ label: String, _ symbol: String) -> NSTabViewItem {
        let vc = NSViewController()
        vc.view = view
        vc.preferredContentSize = view.fittingSize
        let it = NSTabViewItem(viewController: vc)
        it.label = label
        it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return it
    }

    func show(tab: Int) {
        tabs.selectedTabViewItemIndex = tab
        refresh()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    // MARK: 一般

    private func caption(_ text: String) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: text)
        f.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        f.textColor = .secondaryLabelColor
        f.preferredMaxLayoutWidth = 320
        return f
    }

    private func button(_ title: String, _ action: Selector, target: AnyObject? = nil) -> NSButton {
        NSButton(title: title, target: target ?? self, action: action)
    }

    private func general() -> NSView {
        compactBox.target = self; compactBox.action = #selector(compactChanged)
        fallbackBox.target = self; fallbackBox.action = #selector(fallbackChanged)
        zoomSlider.target = self; zoomSlider.action = #selector(zoomChanged)
        bubblePreviewBox.target = self
        bubblePreviewBox.action = #selector(bubblePreviewChanged)
        bubblePopup.addItems(withTitles: ["關閉", "收到新訊息時自動出現", "僅顯示手動釘選的聊天室"])
        bubblePopup.target = self
        bubblePopup.action = #selector(bubbleChanged)
        previewPopup.addItems(withTitles: PreviewMode.allCases.map(\.label))
        previewPopup.target = self; previewPopup.action = #selector(previewChanged)
        zoomSlider.isContinuous = true
        zoomSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        zoomLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true

        let zoomRow = NSStackView(views: [zoomSlider, zoomLabel, button("重設", #selector(zoomReset))])
        let permRow = NSStackView(views: [permissionLabel, button("打開系統通知設定…", #selector(openSystemNotifications))])
        let empty = { NSGridCell.emptyContentView }

        let updates = NSButton(checkboxWithTitle: "每天自動檢查更新", target: nil, action: nil)
        updates.bind(.value, to: app.updates.updater, withKeyPath: "automaticallyChecksForUpdates", options: nil)
        let grid = NSGridView(views: [
            [label("外觀："), compactBox],
            [label("文字大小："), zoomRow],
            [empty(), caption("也可以用 ⌘+、⌘−、⌘0 調整。")],
            [label("系統通知："), permRow],
            [label("通知內容："), previewPopup],
            [empty(), caption("選擇通知橫幅要顯示多少內容。不想讓旁人看到訊息時，選「只顯示收到新訊息」。")],
            [label("補發通知："), fallbackBox],
            [empty(), caption("Facebook 沒送出通知時，App 會依聊天列表與未讀數變化補發一則提醒。若常收到重複提醒可以關掉。")],
            [label("測試："), button("傳送測試通知", #selector(AppDelegate.testNotification), target: app)],
            [label("軟體更新："), updates],
            [label("懸浮泡泡（Beta）："), bubblePopup],
            [empty(), bubblePreviewBox],
            [empty(), caption("預覽依照「通知內容」顯示。按主視窗的圖釘加入聊天室，最多 5 個。點泡泡展開或收合，拖到下方 × 移除。結束 App 後清空。")],
            [label("疑難排解："), button("打開診斷紀錄", #selector(AppDelegate.openLog), target: app)],
            [label("版本："), versionLabel()],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.columnSpacing = 8
        grid.rowSpacing = 10
        for r in [3, 8] { grid.row(at: r).topPadding = 14 }   // group: notifications, tools
        for r in [2, 5, 7] { grid.row(at: r).topPadding = -4 } // captions sit under their control
        return padded(grid)
    }

    private func versionLabel() -> NSTextField {
        let info = Bundle.main.infoDictionary ?? [:]
        let parts = [info["CFBundleShortVersionString"], info["BuildSource"]].compactMap { $0 as? String }
        let field = caption(parts.joined(separator: " · "))
        field.isSelectable = true
        return field
    }

    private func label(_ text: String) -> NSTextField {
        NSTextField(labelWithString: text)
    }

    private func padded(_ content: NSView) -> NSView {
        let v = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: v.topAnchor, constant: 20),
            content.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -20),
            content.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -24),
        ])
        return v
    }

    @objc func bubblePreviewChanged() {
        app.bubbles.previewEnabled = bubblePreviewBox.state == .on
    }
    @objc func bubbleChanged() {
        app.bubbles.mode = BubbleMode(rawValue: bubblePopup.indexOfSelectedItem) ?? .off
        bubblePreviewBox.isEnabled = app.bubbles.mode != .off
        app.titlebar.refresh()
    }
    @objc func compactChanged() { app.setCompact(compactBox.state == .on) }
    @objc func fallbackChanged() { app.setFallback(fallbackBox.state == .on) }
    @objc func previewChanged() {
        if let mode = PreviewMode(rawValue: previewPopup.indexOfSelectedItem) { app.setPreviewMode(mode) }
    }
    @objc func zoomChanged() {
        let z = (zoomSlider.doubleValue * 10).rounded() / 10   // 10% steps
        app.setZoom(z)
    }
    @objc func zoomReset() { app.setZoom(1.0) }
    @objc func openSystemNotifications() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: 帳號

    private func accounts() -> NSView {
        let name = NSTableColumn(identifier: .init("name"))
        name.title = "帳號"
        name.width = 260
        let state = NSTableColumn(identifier: .init("state"))
        state.title = "狀態"
        state.width = 120
        table.addTableColumn(name)
        table.addTableColumn(state)
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.style = .inset
        table.target = self
        table.doubleAction = #selector(switchSelected)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: 170).isActive = true

        let add = button("新增帳號…", #selector(AppDelegate.addAccount), target: app)
        for (b, a) in [(removeButton, #selector(removeSelected)), (renameButton, #selector(renameSelected)),
                       (signOutButton, #selector(signOutSelected)), (switchButton, #selector(switchSelected))] {
            b.target = self; b.action = a
        }
        primaryButton.target = self
        primaryButton.action = #selector(makePrimary)
        let primaryRow = NSStackView(views: [primaryButton, caption("主要帳號的通知會隱藏帳號名稱，其他帳號仍會顯示。")])
        let buttons = NSStackView(views: [add, removeButton, NSView(), renameButton, signOutButton, switchButton])
        buttons.setHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [
            scroll, buttons, primaryRow,
            caption("每個帳號有各自的登入資料。新增後在主視窗登入另一個 Facebook 帳號即可。視窗右上角的選單或 ⌥⌘1–9 可快速切換。「登出」會清除登入資料但保留帳號；「移除」會整個刪掉，不影響 Facebook 帳號本身。"),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        for v in [scroll, buttons] { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stack.widthAnchor.constraint(equalToConstant: 520).isActive = true
        (stack.views.last as? NSTextField)?.preferredMaxLayoutWidth = 520
        return padded(stack)
    }

    var selectedProfile: Profile? {
        let row = table.selectedRow
        let list = app.profiles
        return list.indices.contains(row) ? list[row] : nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int { app.profiles.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let p = app.profiles[row]
        let text: String
        if tableColumn?.identifier.rawValue == "name" {
            text = p.name + (p.id == app.primaryProfileId ? "（主要）" : "")
        } else {
            let n = app.sessions[p.id]?.unread ?? 0
            let parts = [p.id == app.current?.id ? "使用中" : nil, n > 0 ? "\(n) 則未讀" : nil].compactMap { $0 }
            text = parts.joined(separator: " · ")
        }
        let f = NSTextField(labelWithString: text)
        f.lineBreakMode = .byTruncatingTail
        if tableColumn?.identifier.rawValue == "state" { f.textColor = .secondaryLabelColor }
        if p.id == app.current?.id, tableColumn?.identifier.rawValue == "name" {
            f.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        }
        return f
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func updateButtons() {
        let p = selectedProfile
        for b in [renameButton, signOutButton] { b.isEnabled = p != nil }
        removeButton.isEnabled = p != nil && app.profiles.count > 1
        primaryButton.isEnabled = p != nil && p?.id != app.primaryProfileId
        switchButton.isEnabled = p != nil && p?.id != app.current?.id
    }

    @objc func makePrimary() {
        guard let profile = selectedProfile else { return }
        app.primaryProfileId = profile.id
        refresh()
    }

    @objc func switchSelected() { if let p = selectedProfile { app.switchTo(p.id) } }
    @objc func renameSelected() { if let p = selectedProfile { app.renameProfile(p.id) } }
    @objc func signOutSelected() { if let p = selectedProfile { app.signOutProfile(p.id) } }
    @objc func removeSelected() { if let p = selectedProfile { app.removeProfile(p.id) } }

    // MARK: Sync with app state

    func refresh() {
        compactBox.state = app.compact ? .on : .off
        fallbackBox.state = app.fallbackNotify ? .on : .off
        bubblePreviewBox.state = app.bubbles.previewEnabled ? .on : .off
        bubblePreviewBox.isEnabled = app.bubbles.mode != .off
        bubblePopup.selectItem(at: app.bubbles.mode.rawValue)
        previewPopup.selectItem(at: app.previewMode.rawValue)
        zoomSlider.doubleValue = app.zoom
        zoomLabel.stringValue = "\(Int((app.zoom * 100).rounded()))%"

        let keep = selectedProfile?.id ?? app.current?.id
        table.reloadData()
        if let i = app.profiles.firstIndex(where: { $0.id == keep }) {
            table.selectRowIndexes([i], byExtendingSelection: false)
        }
        updateButtons()

        UNUserNotificationCenter.current().getNotificationSettings { st in
            let ok = st.authorizationStatus == .authorized && st.alertSetting != .disabled
            let text = st.authorizationStatus == .notDetermined ? "尚未詢問" : ok ? "✓ 已允許" : "⚠︎ 已關閉"
            Task { @MainActor in
                self.permissionLabel.stringValue = text
                self.permissionLabel.textColor = ok ? .secondaryLabelColor : .systemOrange
            }
        }
    }
}
