import Cocoa
import WebKit

// Compile with Sources/{Policy,Scripts,BubblePage}.swift. No account data or network needed.
@main
@MainActor
struct SwitchWebKit {
    static func url(_ id: Int) -> URL { URL(string: "https://www.facebook.com/messages/t/\(id)")! }

    static func open(_ page: BubblePage, _ id: Int, limit: Int = 4000) async throws -> Int? {
        page.adopt(url(id))
        precondition(!page.ready && page.web.alphaValue == 0)
        let begin = ContinuousClock.now
        page.start()
        page.beginPresentation(widen: {}, finish: { _ in })
        defer { page.endPresentation() }
        while .now - begin < .milliseconds(limit) {
            if page.ready { return Int((ContinuousClock.now - begin) / .milliseconds(1)) }
            try await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    static func js(_ page: BubblePage, _ code: String) async throws -> Any? { try await page.web.evaluateJavaScript(code) }

    static func main() async throws {
        _ = NSApplication.shared
        let page = BubblePage(store: .nonPersistent(), target: url(1))
        let panel = BubblePanel()
        page.web.frame = panel.contentView!.bounds
        panel.contentView?.addSubview(page.web)
        panel.present()
        var loads = [URL]()
        page.load = { loads.append($0) }
        // A small router: the URL changes at once, header after 200 ms, history after 500 ms.
        page.web.loadHTMLString("""
        <div role="navigation" style="height:200px">
          <div role="row"><a href="/messages/t/1"><span dir="auto">Alice</span> <span dir="auto">Hi</span></a></div>
          <div role="row"><a href="/messages/e2ee/t/2"><span dir="auto">Bob</span> <span dir="auto">Yo</span></a></div>
          <div role="row"><a href="/messages/t/4"><span dir="auto">Dan</span> <span dir="auto">Hey</span></a></div>
        </div>
        <main style="height:300px"><h2>Alice</h2>
          <div role="log"><p dir="auto">Hello from Alice</p></div>
          <div><input type="file"><div id="tray"></div><div contenteditable="true" role="textbox"></div></div></main>
        <script>
        document.querySelectorAll('a').forEach(a => a.addEventListener('click', e => {
          e.preventDefault();
          const name = a.querySelector('span').textContent;
          history.pushState({}, '', a.href);
          setTimeout(() => document.querySelector('h2').textContent = name, 200);
          if (name === 'Dan') return;   // its history never arrives
          setTimeout(() => document.querySelector('[role=log]').innerHTML = '<p dir="auto">Hello from ' + name + '</p>', 500);
        }));
        </script>
        """, baseURL: url(1))
        page.warm()
        for _ in 0..<100 where !page.ready { try await Task.sleep(for: .milliseconds(30)) }
        precondition(page.canSwitch, "Parked page is not switchable")

        guard let bob = try await open(page, 2) else { preconditionFailure("No switch") }
        precondition(bob >= 480 && bob < 1500 && loads.isEmpty, "Revealed the outgoing chat after \(bob) ms")
        let same = try await open(page, 2)
        precondition(same != nil && loads.isEmpty, "The chat already shown must not reload")
        print("Passed verified switch (\(bob) ms) and same chat tests")

        // Closing the bubble mid-switch must not let the outgoing chat through later.
        page.adopt(url(1))
        page.start()
        page.beginPresentation(widen: {}, finish: { _ in })
        try await Task.sleep(for: .milliseconds(100))
        page.endPresentation()
        precondition(!page.canSwitch && !page.ready)
        let early = await page.revealIfReady()
        precondition(!early, "Revealed an unfinished switch")
        page.beginPresentation(widen: {}, finish: { _ in })
        for _ in 0..<100 where !page.ready { try await Task.sleep(for: .milliseconds(10)) }
        page.endPresentation()
        let text = try await js(page, "document.querySelector('[role=log]').innerText.trim()") as? String
        precondition(page.canSwitch && loads.isEmpty && text == "Hello from Alice")
        print("Passed interrupted switch tests")

        let empty = await page.isClean()
        precondition(empty)
        for (set, clear) in [
            ("document.querySelector('[role=textbox]').textContent = 'draft'", "document.querySelector('[role=textbox]').textContent = ''"),
            ("document.querySelector('#tray').innerHTML = '<img src=\"blob:x\">'", "document.querySelector('#tray').innerHTML = ''"),
            ("(() => { const d = new DataTransfer(); d.items.add(new File(['x'], 'x')); document.querySelector('input').files = d.files; })()",
             "document.querySelector('input').value = ''")] {
            _ = try await js(page, set + "; 0")
            let dirty = await page.isClean()
            precondition(!dirty, "Missed unsent input: \(set)")
            _ = try await js(page, clear + "; 0")
            let clean = await page.isClean()
            precondition(clean)
        }
        // A page that stops answering is treated as holding a draft.
        page.web.evaluateJavaScript("const end = Date.now() + 700; while (Date.now() < end); 0", completionHandler: nil)
        let stuck = await page.isClean()
        precondition(!stuck)
        try await Task.sleep(for: .milliseconds(600))
        print("Passed draft, attachment and unresponsive page tests")

        // No link: load at once. The page is not replaced here, so it must stay hidden.
        let missing = try await open(page, 9, limit: 600)
        precondition(missing == nil && loads == [url(9)] && !page.canSwitch)
        // An unconfirmed page never switches again; it loads.
        let next = try await open(page, 2, limit: 300)
        precondition(next == nil && loads == [url(9), url(2)])
        loads = []
        page.adopt(url(1))
        for _ in 0..<50 where !page.ready { _ = await page.revealIfReady(); try await Task.sleep(for: .milliseconds(20)) }
        precondition(page.canSwitch)
        // History that never changes falls back to a full load.
        page.adopt(url(4))
        page.start()
        page.beginPresentation(widen: {}, finish: { _ in })
        try await Task.sleep(for: .milliseconds(1200))
        precondition(!page.ready && loads.isEmpty, "Stale history accepted")
        try await Task.sleep(for: .milliseconds(700))
        precondition(loads == [url(4)], "No fallback")
        page.endPresentation()
        print("Passed missing link and stale history fallback tests")
        // A click that becomes an ordinary page load is accepted without loading again.
        loads = []
        page.adopt(url(4))
        for _ in 0..<50 where !page.ready { _ = await page.revealIfReady(); try await Task.sleep(for: .milliseconds(20)) }
        precondition(page.canSwitch)
        page.adopt(url(2))
        page.start()
        page.beginPresentation(widen: {}, finish: { _ in })
        try await Task.sleep(for: .milliseconds(100))
        precondition(!page.ready)
        page.web.loadHTMLString("<main style='height:300px'><div contenteditable='true' role='textbox'></div></main>", baseURL: url(2))
        for _ in 0..<60 where !page.ready { try await Task.sleep(for: .milliseconds(20)) }
        precondition(page.canSwitch && loads.isEmpty, "Loaded a second time")
        page.endPresentation()
        print("Passed click turned page load test")
        try await parked()
    }

    static func parked() async throws {
        let spares = SparePages(), key = NSObject(), store = WKWebsiteDataStore.nonPersistent()
        var loads = [URL]()
        let setup: (BubblePage) -> Void = { $0.load = { loads.append($0) } }
        spares.prepare(key, store: store, setup: setup)
        precondition(loads.isEmpty, "Nothing remote loads without a chat to park on")
        spares.prepare(key, store: store, park: url(1), setup: setup)
        spares.prepare(key, store: store, park: url(2), setup: setup)
        precondition(loads == [url(1)] && spares.count == 1)
        let page = spares.take(key, store: store)
        precondition(page?.target == url(1) && page?.canSwitch == false)
        page?.endPresentation()
        // Messenger drops the chat at the narrow width, where a parked page could never get ready.
        let narrow = BubblePage(store: store, target: url(1))
        narrow.web.loadHTMLString("""
        <style>@media (max-width: 700px) { main { display: none } }</style>
        <main style="height:300px"><div contenteditable="true" role="textbox"></div></main>
        """, baseURL: url(1))
        try await Task.sleep(for: .milliseconds(400))
        let early = await narrow.revealIfReady()
        precondition(!early)
        narrow.warm()
        for _ in 0..<60 where !narrow.ready { try await Task.sleep(for: .milliseconds(50)) }
        precondition(narrow.canSwitch && narrow.needsWideLayout, "Parked page stayed narrow")
        print("Passed parked page tests")
    }
}
