import Cocoa
import WebKit

// Compile with Policy, Scripts and BubblePage. -D BASELINE uses the old 200ms polling loop.
@main @MainActor
struct BubbleTiming {
    static func main() async throws {
        _ = NSApplication.shared
        let panel = BubblePanel()
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }
        let target = URL(string: "https://www.facebook.com/messages/t/1")!
        var times = [Int]()
        var flashes = 0
        for i in 0..<20 {
            let inbox = i % 2 == 1
            let store = WKWebsiteDataStore.nonPersistent()
            #if !BASELINE
            let page = BubblePage.spare(store: store)
            try await Task.sleep(for: .milliseconds(500))
            #endif
            let start = ContinuousClock.now
            #if BASELINE
            let page = BubblePage(store: store, target: target)
            #else
            page.adopt(target)
            #endif
            let web = page.web
            web.frame = panel.contentView!.bounds
            panel.contentView!.addSubview(web)
            defer { page.endPresentation(); web.removeFromSuperview() }
            let initial = inbox ? "<div role=grid>Inbox</div>" : ""
            web.loadHTMLString("""
            <main style="height:300px">\(initial)</main>
            <script>setTimeout(()=>document.querySelector('main').innerHTML =
              '<div contenteditable=true role=textbox>Chat</div>', \(inbox ? 650 : 80));</script>
            """, baseURL: target)
            page.beginPresentation(widen: {}, finish: { _ in })
            #if BASELINE
            while !(await page.revealIfReady()) && ContinuousClock.now - start < .seconds(5) {
                try await Task.sleep(for: .milliseconds(200))
            }
            #else
            while !page.ready && ContinuousClock.now - start < .seconds(5) {
                try await Task.sleep(for: .milliseconds(5))
            }
            #endif
            precondition(page.ready && web.alphaValue == 1)
            let elapsed = (ContinuousClock.now - start).components
            let ms = Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
            let grid = try await web.evaluateJavaScript("!!document.querySelector('[role=grid]')")
            if grid as? Bool == true { flashes += 1 }
            if !inbox { times.append(ms) }
        }
        let sorted = times.sorted()
        print("First display ms", times, "median", (sorted[4]+sorted[5])/2, "inbox flashes", flashes, "/10")
        #if !BASELINE
        precondition(flashes == 0)
        #endif
    }
}
