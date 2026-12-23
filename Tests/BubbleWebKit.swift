import Cocoa
import WebKit

// Compile with Sources/{Policy,Scripts,BubblePage}.swift. No account data or network needed.
@main
@MainActor
struct BubbleWebKit {
    static func main() async throws {
        _ = NSApplication.shared
        let target = URL(string: "https://www.facebook.com/messages/t/1")!
        try await testMainScrollbars(target)
        let page = BubblePage(store: .nonPersistent(), target: target)
        let web = page.web
        precondition(web.alphaValue == 0)
        let panel = BubblePanel()
        precondition(panel.styleMask == [.borderless, .nonactivatingPanel] && panel.canBecomeKey && !panel.isOpaque)
        precondition(panel.contentView?.layer?.masksToBounds == true && web.pageZoom == 1)
        web.frame = panel.contentView!.bounds
        panel.contentView?.addSubview(web)
        let wasActive = NSApp.isActive
        panel.present()
        precondition(NSApp.isActive == wasActive)
        defer { panel.orderOut(nil) }
        try await load(page, "<main>Loading Facebook</main>", target)
        let early = await page.revealIfReady()
        precondition(!early && web.alphaValue == 0)
        // No composer and no log: the timeout offers recovery but never reveals.
        var expanded = false
        var results = [Bool]()
        page.beginPresentation(widen: { expanded = true }, finish: { results.append($0) })
        try await Task.sleep(for: .milliseconds(5500))
        precondition(expanded && page.needsWideLayout && results == [false] && web.alphaValue == 0 && !page.ready)
        // A late thread still reveals through the same presentation.
        _ = try await web.evaluateJavaScript("document.querySelector('main').innerHTML='<div contenteditable=true role=textbox>Aa</div>'")
        for _ in 0..<40 where !page.ready { try await Task.sleep(for: .milliseconds(50)) }
        precondition(page.ready && web.alphaValue == 1 && results == [false, true])
        page.endPresentation()
        web.removeFromSuperview()
        print("Passed timeout recovery without reveal and late success")
        try await testSpareInboxThenChat(panel, target)
        try await testWarmDetached(target)
        try await testRemountedChat(panel, target)
        try await testReadOnlyAndStale(panel, target)
        try await testSkipButton(panel, target)
        try await testOpeningFocus(target)
        try await testPhotoViewer(panel, target)
        for nested in [true, false] {
            let page = BubblePage(store: .nonPersistent(), target: target)
            let web = page.web
            web.frame = panel.contentView!.bounds
            panel.contentView?.addSubview(web)
            defer { web.removeFromSuperview() }
            let main = "<main style='height:300px'><div contenteditable='true'>Test</div></main>"
            let html = """
            <meta http-equiv="Content-Security-Policy" content="img-src 'none'">
            <div role="banner">Facebook</div>
            <div role="navigation" style="height:350px"><a href="/messages/t/1">List</a>
            \(nested ? main : "")</div>\(nested ? "" : main)
            <div id="row"><img width="12" height="12" src="https://a.fbcdn.net/icon">
            <img width="30" height="30" src="https://a.fbcdn.net/a"><svg width="30" height="30">
            <image width="30" height="30" href="https://a.fbcdn.net/b"/></svg></div>
            """
            web.loadHTMLString(html, baseURL: target)
            for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
            try await Task.sleep(for: .milliseconds(600))
            let revealed = await page.revealIfReady()
            precondition(revealed && web.alphaValue == 1)
            precondition(panel.makeFirstResponder(web))
            let fits = try await web.evaluateJavaScript("innerWidth === 560 && document.documentElement.scrollWidth <= innerWidth")
            precondition(fits as? Bool == true)
            _ = try await web.evaluateJavaScript("document.querySelector('[contenteditable]').textContent='draft'")
            web.removeFromSuperview()
            precondition(panel.contentView?.bounds == web.frame)
            panel.contentView?.addSubview(web)
            precondition(page.ready && page.matches && !web.isLoading)
            let result = try await web.evaluateJavaScript("""
            (() => {
              const p = \(bubblePortraitJS)(document.getElementById('row'));
              return [document.querySelector('[role=banner]').offsetHeight === 0,
                      document.querySelector('[contenteditable]').textContent,
                      document.querySelector('main').offsetHeight > 0,
                      !!document.querySelector('[role=navigation]').offsetHeight,
                      p.avatar,p.secondAvatar].join('|');
            })()
            """)
            precondition(result as? String == "true|draft|true|\(nested)|https://a.fbcdn.net/a|https://a.fbcdn.net/b")
        }
        let themed = BubblePage(store: .nonPersistent(), target: target)
        let view = themed.web
        view.frame = panel.contentView!.bounds
        panel.contentView?.addSubview(view)
        view.loadHTMLString("""
        <style>
        body { background:gray; margin:0; padding:16px; height:100vh; box-sizing:border-box }
        .thread { height:100%; background:rgb(43, 52, 71); border-radius:12px }
        .outer { overflow:scroll; height:100%; scrollbar-gutter:stable }
        .offset { position:relative; left:18px; width:calc(100% - 18px); height:calc(100% - 24px) }
        #history { height:75%; overflow-y:scroll; scrollbar-gutter:stable }
        [contenteditable] { padding:10px }
        </style>
        <div class="outer"><main class="thread"><div id="history" role="log"><div style="height:3000px">Messages</div></div>
        <div contenteditable="true" role="textbox">Draft</div></main></div>
        """, baseURL: target)
        for width in [560, 780] {
            view.setFrameSize(NSSize(width: width, height: 630))
            try await Task.sleep(for: .milliseconds(800))
            let fits = try await view.evaluateJavaScript("""
            (() => {
              const m = document.querySelector('.thread'), r = m.getBoundingClientRect();
              const list = document.querySelector('#history');
              list.scrollTop = 230;
              return r.left === 0 && r.top === 0 && r.right === innerWidth && r.bottom === innerHeight &&
                getComputedStyle(m).backgroundColor === 'rgb(43, 52, 71)' &&
                getComputedStyle(m).borderRadius === '0px' &&
                getComputedStyle(document.documentElement).scrollbarWidth === 'none' &&
                getComputedStyle(document.querySelector('.outer')).scrollbarWidth === 'none' &&
                getComputedStyle(list).scrollbarWidth === 'auto' &&
                getComputedStyle(list).scrollbarGutter === 'stable' &&
                getComputedStyle(list).overflowY === 'scroll' &&
                document.elementFromPoint(1,innerHeight-1).closest('.thread') === m &&
                list.scrollTop === 230 && getComputedStyle(document.querySelector('[contenteditable]')).paddingLeft === '10px';
            })()
            """)
            precondition(fits as? Bool == true)
            if width == 560 {
                _ = try await view.evaluateJavaScript("""
                const old = document.querySelector('main');
                old.outerHTML = '<section class="thread offset">' + old.innerHTML + '</section>';
                """)
            }
        }
        print("Passed borderless theme, hidden outer scrollbar, native history scrollbar, scrolling, resize and replacement tests")
        print("Passed WebKit startup mask, banner, retained draft, layout and group avatar tests")
    }

    static func load(_ page: BubblePage, _ html: String, _ url: URL) async throws {
        page.web.loadHTMLString(html, baseURL: url)
        try await Task.sleep(for: .milliseconds(100))
        for _ in 0..<100 where page.web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
    }

    static func attach(_ page: BubblePage, _ panel: NSPanel) {
        page.web.frame = panel.contentView!.bounds
        panel.contentView?.addSubview(page.web)
    }

    // Polls a boolean expression; returns whether it became true.
    static func until(_ web: WKWebView, _ js: String) async throws -> Bool {
        for _ in 0..<60 {
            if try await web.evaluateJavaScript(js) as? Bool == true { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    static let navHidden = "document.querySelector('[role=navigation]').offsetHeight === 0"

    static func testSpareInboxThenChat(_ panel: NSPanel, _ target: URL) async throws {
        // One spare per key, store-checked, discarded on demand.
        let spares = SparePages(), key = NSObject(), store = WKWebsiteDataStore.nonPersistent()
        spares.prepare(key, store: store)
        spares.prepare(key, store: store)
        precondition(spares.count == 1)
        precondition(spares.take(key, store: .nonPersistent()) == nil && spares.count == 0)
        spares.prepare(key, store: store)
        spares.discard(key)
        precondition(spares.count == 0)
        spares.prepare(key, store: store)
        guard let page = spares.take(key, store: store) else { preconditionFailure("No spare") }
        precondition(spares.count == 0)
        let web = page.web
        attach(page, panel)
        defer { web.removeFromSuperview() }
        for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        precondition(page.target == nil && !page.matches && web.alphaValue == 0)
        precondition(web.url == nil || web.url?.scheme == "about", "Spare must stay local")
        page.adopt(target)
        // Inbox grid and search field under the target URL must not reveal.
        try await load(page, """
        <div role="navigation" style="height:200px"><a href="/messages/t/1">Alice</a></div>
        <main style="height:300px"><div role="search"><div contenteditable="true" aria-label="Search Messenger">Search</div></div>
        <div role="grid"><div role="row"><a href="/messages/t/1">Alice</a> Hello</div></div></main>
        """, target)
        var results = [Bool]()
        page.beginPresentation(widen: {}, finish: { results.append($0) })
        for _ in 0..<15 {
            try await Task.sleep(for: .milliseconds(50))
            precondition(web.alphaValue == 0 && !page.ready, "Inbox flashed")
        }
        _ = try await web.evaluateJavaScript("""
        document.querySelector('main').innerHTML = '<div role="log">Hi</div><div contenteditable="true" role="textbox"></div>'
        """)
        for _ in 0..<60 where !page.ready { try await Task.sleep(for: .milliseconds(20)) }
        let hidden = try await web.evaluateJavaScript(navHidden)
        precondition(page.ready && web.alphaValue == 1 && results == [true] && hidden as? Bool == true)
        page.endPresentation()
        // Wrong thread with a full composer never reveals.
        let other = BubblePage(store: .nonPersistent(), target: target)
        attach(other, panel)
        defer { other.web.removeFromSuperview() }
        try await load(other, "<main style='height:300px'><div contenteditable='true' role='textbox'></div></main>",
                       URL(string: "https://www.facebook.com/messages/t/2")!)
        let wrong = await other.revealIfReady()
        precondition(!wrong && other.web.alphaValue == 0)
        print("Passed spare pool, inbox grid then chat, hidden list before reveal and wrong thread")
    }

    static func testWarmDetached(_ target: URL) async throws {
        // Chained timers stand in for a real page's startup; hidden-page throttling
        // stretches this 0.4s chain well past the limit below.
        let page = BubblePage(store: .nonPersistent(), target: target)
        page.web.loadHTMLString("""
        <main style="height:300px"></main><script>
        let n = 0;
        const step = () => {
          if (++n < 20) return setTimeout(step, 20);
          document.querySelector('main').innerHTML = '<div contenteditable="true" role="textbox"></div>';
        };
        step();
        </script>
        """, baseURL: target)
        page.warm()
        for _ in 0..<60 where !page.ready { try await Task.sleep(for: .milliseconds(50)) }
        precondition(page.ready && page.web.window == nil, "Detached page did not load")
        var results = [Bool]()
        page.beginPresentation(widen: {}, finish: { results.append($0) })
        precondition(results == [true], "Warm page did not open immediately")
        page.endPresentation()
        // Opening mid-load hands over to the presentation.
        let early = BubblePage(store: .nonPersistent(), target: target)
        early.warm()
        early.beginPresentation(widen: {}, finish: { results.append($0) })
        try await load(early, "<main style='height:300px'><div contenteditable='true' role='textbox'></div></main>", target)
        for _ in 0..<60 where !early.ready { try await Task.sleep(for: .milliseconds(50)) }
        precondition(early.ready && results == [true, true])
        early.endPresentation()
        print("Passed detached warm-up and opening during warm-up")
    }

    static func testRemountedChat(_ panel: NSPanel, _ target: URL) async throws {
        // The chat unmounts as soon as bubbleLayoutJS hides the list, so its check restores
        // the list for good. Each step is observed in the page; no timing races.
        let page = BubblePage(store: .nonPersistent(), target: target)
        let web = page.web
        attach(page, panel)
        defer { web.removeFromSuperview() }
        try await load(page, """
        <div role="navigation" style="height:200px"><a href="/messages/t/1">Alice</a></div>
        <main style="height:300px"><div role="log">Hi</div><div contenteditable="true" role="textbox">draft</div></main>
        <script>(() => {
          const nav = document.querySelector('[role=navigation]');
          window.chat = document.querySelector('main');
          window.steps = [];
          new MutationObserver(() => {
            const hidden = nav.style.display === 'none';
            if (hidden) { steps.push('hidden'); chat.remove(); steps.push('removed'); }
            else if (!hidden) steps.push('restored');
          }).observe(nav, {attributes: true, attributeFilter: ['style']});
        })();</script>
        """, target)
        let gaveUp = try await until(web, "steps.join() === 'hidden,removed,restored'")
        precondition(gaveUp, "Layout did not hide, unmount and restore in order")
        let none = await page.revealIfReady()
        precondition(!none && web.alphaValue == 0)
        _ = try await web.evaluateJavaScript("document.body.append(chat); 1")
        // Hiding the list again would remove the chat again. Require two
        // observations of the same real chat after restoration.
        let first = await page.revealIfReady()
        precondition(!first && web.alphaValue == 0)
        _ = try await web.evaluateJavaScript("chat.remove(); 1")
        let gone = await page.revealIfReady()
        precondition(!gone && web.alphaValue == 0)
        _ = try await web.evaluateJavaScript("document.body.append(chat); 1")
        let unstable = await page.revealIfReady()
        precondition(!unstable && web.alphaValue == 0)
        let back = await page.revealIfReady()
        precondition(back && web.alphaValue == 1)
        try await Task.sleep(for: .milliseconds(500))
        let state = try await web.evaluateJavaScript("""
        [steps.join(), document.querySelector('[contenteditable]').textContent].join('|')
        """)
        precondition(state as? String == "hidden,removed,restored|draft", "Repeated hide or lost draft")
        var results = [Bool]()
        page.beginPresentation(widen: {}, finish: { results.append($0) })
        precondition(results == [true])
        page.endPresentation()
        print("Passed remounted chat requiring visible list, stable reveal and retained draft")
    }

    static func testReadOnlyAndStale(_ panel: NSPanel, _ target: URL) async throws {
        let page = BubblePage(store: .nonPersistent(), target: target)
        let web = page.web
        attach(page, panel)
        defer { web.removeFromSuperview() }
        try await load(page, "<main style='height:300px'><div role='log'></div></main>", target)
        let empty = await page.revealIfReady()
        precondition(!empty && web.alphaValue == 0)
        // An ended presentation must not call back past its deadline, even if the thread loads.
        var stale = false
        page.beginPresentation(widen: { stale = true }, finish: { _ in stale = true })
        page.endPresentation()
        _ = try await web.evaluateJavaScript("document.querySelector('[role=log]').textContent = 'Earlier messages'")
        try await Task.sleep(for: .milliseconds(5500))
        precondition(!stale && !page.ready && web.alphaValue == 0)
        // Queue a busy script first, so the probe is deterministically in flight behind it.
        web.evaluateJavaScript("(() => { const e = Date.now() + 500; while (Date.now() < e); return 1; })()",
                               completionHandler: nil)
        let began = ContinuousClock.now
        let inFlight = Task { await page.revealIfReady() }
        try await Task.sleep(for: .milliseconds(100))
        page.endPresentation()
        let invalidated = await inFlight.value
        precondition(ContinuousClock.now - began >= .milliseconds(300), "Probe was not in flight")
        precondition(!invalidated && !page.ready && web.alphaValue == 0)
        let readOnly = await page.revealIfReady()
        precondition(readOnly && page.ready && web.alphaValue == 1)
        var reopened = [Bool]()
        page.beginPresentation(widen: {}, finish: { reopened.append($0) })
        precondition(reopened == [true])
        page.endPresentation()
        print("Passed read-only history, stale deadline and in-flight invalidation tests")
    }

    static func testSkipButton(_ panel: NSPanel, _ target: URL) async throws {
        let page = BubblePage(store: .nonPersistent(), target: target)
        attach(page, panel)
        defer { page.web.removeFromSuperview() }
        let skip = "<div role='button' tabindex='0' class='skip'>跳到主要內容</div>"
        try await load(page, """
        <div id="top">\(skip)</div><main style="height:300px"><div role="button" id="call">Call</div>
        <div role="log">Hi<div role="button" id="message">跳到主要內容</div></div>
        <div contenteditable="true" role="textbox"></div></main>
        """, target)
        let revealed = await page.revealIfReady()
        let state = "['.skip','#call','#message'].map(s => document.querySelector(s).offsetHeight > 0).join()"
        let shown = try await page.web.evaluateJavaScript(state)
        precondition(revealed && shown as? String == "false,true,true", "Skip button visible or another control hidden")
        // Messenger may render it again later.
        _ = try await page.web.evaluateJavaScript("document.querySelector('#top').innerHTML = \"\(skip)\"; 1")
        let hidden = try await until(page.web, "document.querySelector('.skip').offsetHeight === 0")
        precondition(hidden, "Skip button returned")
        print("Passed hidden skip button, including after a re-render")
    }

    static func testOpeningFocus(_ target: URL) async throws {
        // A preloaded page, opened twice as Bubbles.present does.
        let page = BubblePage(store: .nonPersistent(), target: target)
        try await load(page, """
        <div role="button" tabindex="0" id="first">跳到訊息</div>
        <main style="height:300px"><div role="log">Hi</div><div contenteditable="true" role="textbox" id="input"></div></main>
        """, target)
        let revealed = await page.revealIfReady()
        precondition(revealed)
        for expected in ["", "input"] {
            let panel = BubblePanel()
            attach(page, panel)
            panel.makeKeyAndOrderFront(nil)
            precondition(panel.isKeyWindow && panel.firstResponder !== page.web)
            precondition(panel.makeFirstResponder(page.web))
            try await Task.sleep(for: .milliseconds(300))
            let focused = try await page.web.evaluateJavaScript("document.activeElement.id")
            precondition(focused as? String == expected, "Opening focused \(focused ?? "nothing")")
            _ = try await page.web.evaluateJavaScript("document.querySelector('#input').focus(); 1")
            page.web.removeFromSuperview()
            panel.orderOut(nil)
        }
        print("Passed opening without focusing a page button, and reopening with the composer focused")
    }

    static func testPhotoViewer(_ panel: NSPanel, _ target: URL) async throws {
        let page = BubblePage(store: .nonPersistent(), target: target)
        attach(page, panel)
        defer { page.web.removeFromSuperview() }
        // Messenger keeps the chat mounted but hidden behind the viewer. Its card is 32 pt short by itself.
        try await load(page, """
        <style>
        body { margin:0 } #chat { height:100vh } #card { height:calc(100vh - 32px) }
        #tools { opacity:0; position:fixed; height:40px; top:calc((var(--header-height) - 40px) / 2) }
        </style>
        <div id="chat"><main id="card"><div role="log">Hi<div role="dialog" id="message">Photo</div></div>
        <div contenteditable="true" role="textbox"></div></main></div><div id="viewer"></div>
        """, target)
        let revealed = await page.revealIfReady()
        let filled = "document.querySelector('#card').getBoundingClientRect().height === innerHeight"
        let before = try await until(page.web, filled)
        precondition(revealed && before)
        _ = try await page.web.evaluateJavaScript("""
        document.querySelector('#chat').style.display = 'none';
        document.querySelector('#viewer').innerHTML = '<div role="dialog"><div id="tools"><div role="button" aria-label="關閉">x</div></div></div>'; 1
        """)
        try await Task.sleep(for: .milliseconds(500))
        let tools = try await page.web.evaluateJavaScript("""
        (el => [el.getBoundingClientRect().top, getComputedStyle(el).opacity].join())(document.querySelector('#tools'))
        """)
        precondition(tools as? String == "8,1", "Close button is off screen or transparent")
        // Read in the same turn: any later refill would already have shifted the history.
        let after = try await page.web.evaluateJavaScript("""
        document.querySelector('#viewer').innerHTML = '';
        document.querySelector('#chat').style.display = '';
        [\(filled), getComputedStyle(document.querySelector('#message')).getPropertyValue('--header-height').trim()].join()
        """)
        precondition(after as? String == "true,0px", "Chat was refilled after the viewer closed")
        print("Passed photo viewer close button and unchanged chat layout after closing")
    }

    static func testMainScrollbars(_ target: URL) async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: chatInfoJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: NSMakeRect(0,0,1100,760), configuration: config)
        let panel = NSPanel(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: false)
        panel.contentView = view
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }
        view.loadHTMLString("""
        <!DOCTYPE html><style>html{overflow-y:scroll}body{margin:0}
        section{display:flex;height:100vh;overflow-y:auto}footer{height:1px}
        div.frame{width:50%;padding:16px;background:gray;box-sizing:border-box}main{border-radius:8px}nav{width:50%}nav,main{height:100%;overflow-y:scroll}article{height:2500px}</style>
        <section><nav><article>List</article></nav><div class="frame"><main><article>History</article><div contenteditable="true" role="textbox"></div></main></div></section>
        <footer></footer>
        """, baseURL: target)
        for path in ["/messages/t/1", "/", "/messages/t/2"] {
            try await Task.sleep(for: .milliseconds(450))
            let result = try await view.evaluateJavaScript("""
            (() => {
              const main = document.querySelector('main');
              const box = main.getBoundingClientRect();
              const gap = location.pathname === '/' ? 16 : 0;
              if (box.top !== gap || box.left !== document.documentElement.clientWidth/2 + gap ||
                  box.bottom !== innerHeight-gap || box.right !== document.documentElement.clientWidth-gap ||
                  getComputedStyle(main).borderRadius !== (gap ? '8px' : '0px')) return 'frame';
              const bars = ['html','section','nav','main'].map(s => {
                const el = document.querySelector(s);
                if (s === 'nav' || s === 'main') {
                  el.scrollTop = 180;
                  if (el.scrollTop !== 180) return 'blocked';
                }
                if (s === 'html') {
                  if (location.pathname !== '/' && innerWidth - el.clientWidth > 1) return 'gap';
                  return getComputedStyle(el).overflowY;
                }
                return getComputedStyle(el).scrollbarWidth;
              });
              return location.pathname + ':' + bars.join(',');
            })()
            """)
            let outer = path == "/" ? "scroll" : "hidden"
            precondition(result as? String == "\(path):\(outer),auto,auto,auto")
            let next = path == "/" ? "/messages/t/2" : "/"
            _ = try await view.evaluateJavaScript("history.pushState({}, '', '\(next)'); document.querySelector('footer').replaceChildren(document.createElement('span'));")
        }
        _ = try await view.evaluateJavaScript("document.querySelector('footer').innerHTML='<div style=height:100px></div>';")
        try await Task.sleep(for: .milliseconds(400))
        let restored = try await view.evaluateJavaScript("getComputedStyle(document.documentElement).overflowY")
        precondition(restored as? String == "scroll")
        // The split itself can reserve space outside the chat column.
        _ = try await view.evaluateJavaScript("""
        history.pushState({}, "", "/messages/t/3");
        document.querySelector('footer').replaceChildren();
        document.querySelector('section').style.cssText =
          'box-sizing:border-box;padding:0 18px 35px 0';
        document.querySelector('.frame').style.padding = '0';
        window.dispatchEvent(new Event('resize'));
        """)
        for zoom in [1.0, 1.1, 0.9] {
            view.pageZoom = zoom
            try await Task.sleep(for: .milliseconds(500))
            let gaps = try await view.evaluateJavaScript("""
            (() => {
              const chat = document.querySelector('main').getBoundingClientRect();
              const list = document.querySelector('nav').getBoundingClientRect();
              return [innerWidth-chat.right, innerHeight-chat.bottom, chat.left-list.right, chat.top];
            })()
            """) as! [Double]
            precondition(gaps.allSatisfy { abs($0) <= 1 }, "Zoom \(zoom), gaps \(gaps)")
        }
        print("Passed main window outer scrollbar, nested scrolling and navigation tests")
    }
}
