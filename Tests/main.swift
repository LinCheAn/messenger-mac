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
let a = URL(string: thread)!
let b = URL(string: page + "/messages/t/456")!
precondition(Policy.reading(a, page:a, focused:true))
precondition(!Policy.reading(b, page:a, focused:true))
precondition(!Policy.reading(nil, page:a, focused:true))
precondition(!Policy.reading(a, page:a, focused:false))
_ = fallback.record(.web, at:now, target:a)
let other = fallback.record(.row, at:now+1, target:b)!
precondition(fallback.record(.row, at:now+1, target:a) == nil)
precondition(fallback.take(other, unread:0)?.target == b)
let first = fallback.record(.row, at:now+4, target:a)!
let second = fallback.record(.row, at:now+4, target:b)!
let repeatA = fallback.record(.row, at:now+4.5, target:a)!
_ = fallback.record(.web, at:now+5, target:b)
precondition(fallback.take(first, unread:1) != nil)
precondition(fallback.take(second, unread:1) == nil)
precondition(fallback.take(repeatA, unread:1) != nil)
let c = fallback.record(.count, at:now+8, baseline:2)!
let d = fallback.record(.count, at:now+8, baseline:3)!
precondition(fallback.take(c, unread:3) != nil)
precondition(fallback.take(d, unread:3) == nil)
let pending = fallback.record(.title, at:now+12, title:"Demo")!
fallback.cancel()
precondition(fallback.take(pending, unread:1) == nil)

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
precondition(js.evaluateScript("""
(() => {
  location.origin = 'https://www.facebook.com';
  location.pathname = '/messages/t/123/';
  let clicks = 0;
  const item = {origin: location.origin, pathname: '/messages/e2ee/t/456/',
    hasAttribute: () => false, click: () => clicks++};
  document.querySelectorAll = () => [{...item, origin:'https://example.org', click:()=>clicks+=10}, item];
  const live = new Notification('Demo');
  live.onclick = () => clicks += 100;
  return __nativeNotificationClicked('', '/messages/t/123') && clicks === 0 &&
    __nativeNotificationClicked(live._id, '/messages/e2ee/t/456') && clicks === 1 &&
    __nativeNotificationClicked('', '/messages/e2ee/t/456/') && clicks === 2 &&
    !__nativeNotificationClicked('', '/messages/t/456') &&
    !__nativeNotificationClicked(live._id, '/messages/t/12') && clicks === 2;
})()
""").toBool())
print("Passed policy, badge, notification and JavaScript bridge tests")
precondition(js.evaluateScript("""
var callbacks=[], hits=[], rowData={text:'Demo hello · 1m', unread:true};
location.origin='https://www.facebook.com';
location.href=location.origin+'/messages/t/123';
var URL=class { constructor(h){this.origin=location.origin;this.pathname=h.slice(this.origin.length)} };
var MutationObserver=class {constructor(f){callbacks.push(f)} observe(){}};
var setInterval=()=>{}, setTimeout=f=>{f();return null};
var link={href:location.origin+'/messages/t/456',closest(){return this},
 getAttribute(){return rowData.unread?'未讀訊息':''},
 querySelectorAll(){return []}, querySelector(){return null},
 cloneNode(){return {textContent:rowData.text,querySelector:link.querySelector,querySelectorAll(){return []}}}};
document={title:'Facebook',readyState:'complete',querySelectorAll:q=>q.startsWith('a[')?[link]:[]};
var reads=[];
webkit.messageHandlers.bubbleRead={postMessage:x=>reads.push(x)};
webkit.messageHandlers.row={postMessage:x=>hits.push(x)};
webkit.messageHandlers.title=webkit.messageHandlers.bell={postMessage(){}};
true
""").toBool())
js.evaluateScript(bridgeJS)
precondition(js.evaluateScript("""
callbacks[0]();
rowData.text='Demo hello · 2m';callbacks[0]();
hits.length===0
""").toBool())
precondition(js.evaluateScript("""
rowData.text='Demo new';callbacks[0]();callbacks[0]();
rowData.text='Demo again';callbacks[0]();
rowData.unread=false;rowData.text='Demo read';callbacks[0]();
reads.length===1 && reads[0]===link.href && hits.length===2 && hits.every(x=>x.url===link.href && !('text' in x))
""").toBool())
print("Passed unread row, repeated preview, timestamp and read-state tests")
precondition(PreviewMode.hidden.format("小明","你好") == ("Messenger","收到新訊息"))
precondition(PreviewMode.sender.format("小明","你好") == ("小明","收到新訊息"))
precondition(PreviewMode.message.format("小明","你好") == ("小明","你好"))
precondition(PreviewMode.message.format(nil,nil) == ("Messenger","收到新訊息"))
precondition(PreviewMode.senderFromTitle("小明 傳送了訊息給你") == "小明")
let merged = fallback.record(.count, at:now+30)!
_ = fallback.record(.title, at:now+30, title:"小明 傳送了訊息給你")
_ = fallback.record(.row, at:now+31, target:a, title:"小明", snippet:"你好")
let note = fallback.take(merged, unread:1)!
precondition(note.sender == "小明" && note.snippet == "你好")
precondition(js.evaluateScript("""
link.querySelector=()=>({textContent:'小明'});
rowData.unread=true;rowData.text='小明晚上一起吃飯嗎？ · 1m';callbacks[0]();
hits[2].name==='小明' && hits[2].snippet==='晚上一起吃飯嗎？'
""").toBool())
print("Passed notification privacy modes, merged signals and sender/snippet extraction")

func orders(_ items: [Fallback.Source]) -> [[Fallback.Source]] {
    if items.isEmpty { return [[]] }
    return items.flatMap { first in orders(items.filter { $0 != first }).map { [first] + $0 } }
}
let web = Fallback.Web(id:"demo", tag:"chat", icon:nil)
for order in orders([.web,.row,.title,.count]) {
    var queue = Fallback()
    var ids = [UUID]()
    for source in order {
        let id: UUID?
        switch source {
        case .web: id = queue.preview(source, at:now, title:"小明", snippet:"你好", web:web)
        case .row: id = queue.preview(source, at:now, target:a, title:"小明", snippet:"你好")
        case .title: id = queue.preview(source, at:now, title:"小明 傳送了訊息給你")
        case .count: id = queue.preview(source, at:now)
        }
        if let id { ids.append(id) }
    }
    precondition(ids.count == 1)
    let result = queue.take(ids[0], unread:1)!
    precondition(result.sender=="小明" && result.snippet=="你好" && result.target==a && result.web?.id=="demo")
    precondition(queue.take(ids[0], unread:1)==nil)
}
var q = Fallback()
let firstID = q.preview(.row, at:now, target:a, title:"小明", snippet:"早安")!
precondition(q.take(firstID, unread:1) != nil)
precondition(q.preview(.web, at:now+3, target:a, title:"小明", snippet:"早安", web:web)==nil)
precondition(q.preview(.title, at:now+4, title:"小明 傳送了訊息給你")==nil)
precondition(q.preview(.count, at:now+4)==nil)
precondition(q.preview(.row, at:now+4, target:b, title:"小明", snippet:"早安") != nil)
precondition(q.preview(.row, at:now+4, target:a, title:"小明", snippet:"午安") != nil)
precondition(q.preview(.row, at:now+8, target:a, title:"小明", snippet:"早安") != nil)
print("Passed all 24 signal orders, delayed duplicates, separate conversations and distinct texts")
var duplicateWeb = Fallback()
let webID = duplicateWeb.preview(.web, at:now, target:a, title:"Amy", snippet:"Hello", web:web)!
precondition(duplicateWeb.preview(.web, at:now+1, target:a, title:"Amy", snippet:"Hello", web:.init(id:"second",tag:"chat",icon:nil)) == nil)
precondition(duplicateWeb.take(webID, unread:0)?.snippet == "Hello")
print("Passed repeated web signal with regenerated notification ID")

precondition(js.evaluateScript("""
link.querySelector=()=>({textContent:'Demo'});
rowData.unread=true;rowData.text='未讀訊息：Demo 你好';__messengerScan();__messengerScan();
hits.length===4 && hits[3].name==='Demo' && hits[3].snippet==='你好'
""").toBool())
var late = Fallback()
let missing = late.preview(.row, at:now, target:a, title:"Amy", snippet:"收到新訊息")!
precondition(late.ready == nil && late.pending(missing))
precondition(late.preview(.row, at:now+4, target:a, title:"Amy", snippet:"Hi") == nil)
precondition(late.ready == missing && late.take(missing, unread:1)?.snippet == "Hi")
precondition(!late.pending(missing))
let delayed = late.preview(.row, at:now, target:b, title:"Amy")!
precondition(late.take(delayed, unread:1)?.snippet == nil)
precondition(late.preview(.row, at:now+7, target:b, title:"Amy", snippet:"Hello") == nil)
precondition(late.ready == delayed && late.take(delayed, unread:1)?.update == true)
precondition(late.take(delayed, unread:1) == nil)
print("Passed rescan, placeholder, late enrichment and single delivery tests")
precondition(js.evaluateScript("""
link.innerText='在線上\\nDemo\\n小明：晚安！ · 1m';
rowData.text='狀態Demo小明：晚安！';callbacks[0]();
hits.length===5 && hits[4].snippet==='小明：晚安！'
""").toBool())

precondition(!PreviewMode.message.allowsCountOnlyNotification)
precondition(PreviewMode.hidden.allowsCountOnlyNotification)
precondition(PreviewMode.sender.allowsCountOnlyNotification)
precondition(js.evaluateScript("""
__messengerScan(); __messengerScan();
hits.length===5
""").toBool())
precondition(js.evaluateScript("""
link.innerText='Demo 新訊息'; rowData.text='Demo 新訊息'; __messengerScan();
hits.length===6 && hits[5].snippet==='新訊息'
""").toBool())
print("Passed badge-only policy, repeated scans and subsequent real message")
precondition(PreviewMode.message.format("香蕉🍌大幫","香蕉🍌大幫未讀訊息：Kevin: 超好笑") == ("香蕉🍌大幫","Kevin: 超好笑"))
precondition(PreviewMode.message.format("群組(1)","群組(1) 未讀訊息 : 小明：晚安").body == "小明：晚安")
precondition(PreviewMode.message.format("群組","群組公告未讀訊息：你好").body == "群組公告未讀訊息：你好")
precondition(PreviewMode.message.format("群組","未讀訊息: 小明：晚安") == ("群組","小明：晚安"))
precondition(PreviewMode.message.format("小明","未讀訊息: 小明：晚安") == ("小明","晚安"))
precondition(PreviewMode.message.format("小明","小明 : 你好") == ("小明","你好"))
precondition(PreviewMode.message.format("小明","小明哥：你好").body == "小明哥：你好")
precondition(PreviewMode.message.format("小明","小明今天有空嗎？").body == "小明今天有空嗎？")
precondition(PreviewMode.message.format("小明"," 未讀訊息 ：你好").body == "你好")
precondition(PreviewMode.message.format("小明","請看未讀訊息: 你好").body == "請看未讀訊息: 你好")
print("Passed preview prefix tests")
let alt = Profile(id:"a", name:"工作")
let home = Profile(id:"b", name:"本帳")
precondition(Profile.primaryID([alt,home], saved:nil) == "b")
precondition(Profile.primaryID([alt,home], saved:"a") == "a")
precondition(Profile.primaryID([alt], saved:"b") == "a")
precondition(home.notificationLabel(primary:"b") == nil)
precondition(alt.notificationLabel(primary:"b") == "工作")
precondition(home.notificationLabel(primary:"a") == "本帳")
print("Passed primary account selection, removal and labels")

precondition(js.evaluateScript("""
link.querySelector=()=>({textContent:'小明'});
link.innerText='小明 對你的訊息表示了回應';
var startHits=hits.length, reaction='❤️';
link.cloneNode=()=>({
 textContent:'小明對你的訊息表示了回應', querySelector:link.querySelector,
 querySelectorAll(q){
   if (!q.startsWith('img')) return [];
   return ['小明的大頭貼照',reaction].map(label=>({
     getAttribute:key=>key==='alt'?label:'',
     replaceWith:value=>{this.textContent+=value}
   }));
 }
});
callbacks[0]();callbacks[0]();
reaction='👩🏽‍💻';callbacks[0]();
hits.length===startHits+2 && hits[startHits].snippet==='對你的訊息表示了回應❤️' &&
hits[startHits+1].snippet==='對你的訊息表示了回應👩🏽‍💻'
""").toBool())
print("Passed image reaction and emoji-only change tests")

let sidebar = JSContext()!
sidebar.evaluateScript("""
var window = this, location = {protocol:'https:', hostname:'www.facebook.com', pathname:'/messages/e2ee/t/123/'};
var expanded = true, hits = 0, saved = null, capture, schedule, flush;
var localStorage = {getItem: () => saved, setItem: (_, v) => saved = v};
function setTimeout(fn) { flush = fn; }
function addEventListener() {}
function MutationObserver(fn) { schedule = fn; this.observe = () => {}; }
const control = (label, visible) => ({
  getAttribute: key => key === 'aria-expanded' ? String(expanded) : label,
  getClientRects: () => visible ? [1] : [],
  closest() { return this; },
  click() { capture({target:this}); expanded = !expanded; hits++; }
});
const header = control('對話資料', true);
var document = {
  documentElement: {toggleAttribute(){}, appendChild(){}},
  createElement: () => ({}), querySelector: () => null,
  addEventListener: (_, fn) => capture = fn,
  querySelectorAll: () => [control('聊天室資訊', true), control('對話資料', false), header]
};
""")
func checkSidebar(_ script: String) {
    precondition(sidebar.evaluateScript(script).toBool(), script)
}
sidebar.evaluateScript(chatInfoJS)
checkSidebar("flush(); saved === 'true' && hits === 0")
checkSidebar(toggleChatInfoJS)
checkSidebar("saved === 'false' && !expanded && hits === 1")
checkSidebar("location.pathname='/messages/t/456'; expanded=true; schedule(); flush(); !expanded && hits === 2")
checkSidebar("schedule(); flush(); hits === 2 && saved === 'false'")
sidebar.evaluateScript("expanded=true")
sidebar.evaluateScript(chatInfoJS)
checkSidebar("flush(); !expanded && hits === 3")
checkSidebar("header.click(); saved === 'true' && expanded")
sidebar.evaluateScript("expanded=false")
sidebar.evaluateScript(chatInfoJS)
checkSidebar("flush(); expanded && hits === 5")
sidebar.evaluateScript("location.pathname = '/'")
precondition(!sidebar.evaluateScript(toggleChatInfoJS).toBool())
print("Passed chat sidebar persistence tests")

for mode in [BubbleMode.off, .automatic, .pinned] {
    precondition(mode.accepts(pin: true, alreadyPinned: false) == (mode != .off))
    precondition(mode.accepts(pin: false, alreadyPinned: true) == (mode != .off))
    precondition(mode.accepts(pin: false, alreadyPinned: false) == (mode == .automatic))
}
print("Passed bubble mode tests")

precondition(Policy.suppressNotification(a, main: a, bubble: b))
precondition(Policy.suppressNotification(b, main: a, bubble: b))
precondition(Policy.suppressNotification(a, main: nil, bubble: URL(string: page + "/messages/t/123")))
precondition(!Policy.suppressNotification(a, main: b, bubble: nil))
precondition(!Policy.suppressNotification(nil, main: a, bubble: b))
var muted = Fallback()
let pendingChat = muted.record(.count, at: now)!
_ = muted.record(.row, at: now+1, target: a, suppress: true)
precondition(muted.take(pendingChat, unread: 1) == nil)
let mutedPreview = muted.preview(.web, at: now, target: b, suppress: true)!
precondition(muted.take(mutedPreview, unread: 1) == nil)

precondition(Policy.matchesCollapsedBubble(a, bubble: URL(string: page + "/messages/t/123")!, sameSession: true, expanded: false))
precondition(!Policy.matchesCollapsedBubble(a, bubble: a, sameSession: false, expanded: false))
precondition(!Policy.matchesCollapsedBubble(a, bubble: a, sameSession: true, expanded: true))
precondition(!Policy.matchesCollapsedBubble(b, bubble: a, sameSession: true, expanded: false))
precondition(!Policy.matchesCollapsedBubble(nil, bubble: a, sameSession: true, expanded: false))
print("Passed collapsed bubble preview routing tests")

do {
    let mode = PreviewMode.message
    let direct = mode.format("小林", "小林：明天 10:30 見")
    precondition(mode.bubbleLines(direct, name: "小林", multipleAvatars: false) == ["明天 10:30 見"])
    precondition(mode.bubbleLines(direct, name: "朋友", multipleAvatars: false).count == 2)
    precondition(mode.bubbleLines(direct, name: "小林", multipleAvatars: true).count == 2)
    precondition(mode.bubbleLines(mode.format("朋友", "小林：早安"), name: "朋友", multipleAvatars: false) == ["朋友", "小林：早安"])
    precondition(PreviewMode.sender.bubbleLines(PreviewMode.sender.format("小林", "早安"), name: "小林", multipleAvatars: false).first == "小林")
    print("Passed bubble preview layout tests")
}
