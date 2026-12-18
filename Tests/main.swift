import Foundation
import JavaScriptCore

let page = "https://www.facebook.com"
let thread = page + "/messages/e2ee/t/123/"
precondition(Policy.trustedPage(URL(string: page)))
precondition(!Policy.trusted("https", "www.facebook.com", 443, main: false))
for url in ["http://www.facebook.com", page + ".example.org", page + ":8443", "about:blank", "https://l.facebook.com"] {
    precondition(!Policy.trustedPage(URL(string: url)))
}
precondition(Policy.conversation(thread + "?ref=test")?.absoluteString == thread)
precondition(Policy.conversation(page + "/messages/t/alice") == nil)
precondition(Policy.conversation("https://example.org/messages/t/123") == nil)
precondition(Policy.avatar(URL(string: "https://scontent.xx.fbcdn.net/p.jpg")!))
precondition(!Policy.avatar(URL(string: "https://fbcdn.net.example.org/p.jpg")!))
precondition(Policy.count("(12+) Messenger") == 12)
precondition(Policy.count("Facebook") == nil)
precondition(Policy.badge([5,2]) == "7")
precondition(Policy.badge([0,2]) == "2")
precondition(Policy.badge([0]) == nil)

let now = Date()
var fallback = Fallback()
fallback.schedule(at: now, count: 3)
fallback.schedule(at: now, count: 0, title: "Test")
precondition(fallback.take(at: now, unread: 3) == nil)
precondition(fallback.take(at: now + 2, unread: 3) == "Test")
precondition(fallback.take(at: now + 3, unread: 3) == nil)
fallback.schedule(at: now + 4, count: 4)
fallback.receivedWeb(at: now + 5)
precondition(fallback.take(at: now + 7, unread: 4) == nil)
fallback.schedule(at: now + 7, count: 5)
precondition(fallback.pending == nil)
fallback.schedule(at: now + 12, count: 6)
precondition(fallback.take(at: now + 15, unread: 5) == nil)

let js = JSContext()!
js.exceptionHandler = { _, e in fatalError(e?.toString() ?? "JS exception") }
js.evaluateScript("""
var window = this, location = { protocol:'https:', hostname:'example.org', port:'' };
var navigator = {}, document = { readyState:'loading', addEventListener() {} };
var EventTarget = class { dispatchEvent() {} }, Event = class {};
var setTimeout = () => {}, received, clicked = false;
var webkit = {messageHandlers:{notify:{postMessage(x){received=x}}}};
""")
js.evaluateScript(bridgeJS)
precondition(js.evaluateScript("typeof Notification === 'undefined'").toBool())
js.evaluateScript("location.hostname = 'www.facebook.com'")
js.evaluateScript(bridgeJS)
precondition(js.evaluateScript("""
var n = new Notification("Demo"); n.onclick = () => clicked = true;
__nativeNotificationClicked(received.id) && clicked
""").toBool())
precondition(js.evaluateScript("n.close(); !__nativeNotificationClicked(received.id)").toBool())
fallback.schedule(at: now + 20, count: 1)
fallback.cancel()
precondition(fallback.take(at: now + 24, unread: 1) == nil)
print("Passed policy, badge, notification and JavaScript bridge tests")
