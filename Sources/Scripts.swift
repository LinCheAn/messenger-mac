import Foundation

// MARK: - Injected scripts

/// Replaces window.Notification so Facebook's web notifications are forwarded
/// to the native app (WKWebView has no working Notification API of its own).
let bridgeJS = """
(() => {
  if (location.protocol !== 'https:' || location.port ||
      !\(Policy.hosts).includes(location.hostname)) return;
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
      post({ id: this._id, title: this.title, body: this.body, tag: this.tag, icon: abs(this.icon), target: abs(this.data?.url) });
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
  const conversationLinks = () => document.querySelectorAll('a[href*="/messages/t/"],a[href*="/messages/e2ee/t/"]');
  const normalizePath = path => path.endsWith('/') ? path.slice(0, -1) : path;
  window.__nativeNotificationClicked = (id, path) => {
    // Swift supplies a validated conversation path. Let Facebook's router handle the click.
    if (path) {
      const target = normalizePath(path);
      if (normalizePath(location.pathname) === target) return true;
      for (const link of conversationLinks()) {
        if (link.origin !== location.origin || normalizePath(link.pathname) !== target ||
            (link.target && link.target !== '_self') || link.hasAttribute('download')) continue;
        link.click();
        return true;
      }
      return false;
    }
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
  let lastTitle, lastBell, bell;
  const readBell = () => {
    const pattern = /^(?:通知|Notifications)[，,]\\s*(\\d+)\\s*(?:則未讀|unread)/i;
    let match = bell?.isConnected && bell.getAttribute('aria-label')?.match(pattern);
    if (!match) {
      for (const el of document.querySelectorAll('[aria-label^="通知"],[aria-label^="Notifications" i]')) {
        match = el.getAttribute('aria-label').match(pattern);
        if (match) { bell = el; break; }
      }
    }
    const n = match ? Number(match[1]) : 0;
    if (n !== lastBell) {
      lastBell = n;
      window.webkit.messageHandlers.bell.postMessage(n);
    }
  };
  const update = () => {
    if (lastTitle === document.title) return;
    lastTitle = document.title;
    readBell();
    window.webkit.messageHandlers.title.postMessage(lastTitle);
  };
  // Keep previews in page memory only. Ignore timestamps, initial hydration and scroll-in history.
  const rows = new Map();
  let readyAt = 0, timer;
  let sampled = false;
  const tidy = t => t.replace(/[\\u200b\\u200e\\u200f\\u202a-\\u202e\\u2066-\\u2069\\ufeff]/g,'').replace(/\\s+/g,' ').trim();
  const extract = (text,name) => {
    if (!name) return '';
    const i = text.indexOf(name);
    if (i < 0) return '';
    return text.slice(i+name.length).trim()
      .replace(/(?:[·•]\\s*|\\s+)(?:剛剛|現在|now|\\d+\\s*(?:分鐘|小時|天|週|秒|[smhdw])(?:前)?|\\d{1,2}:\\d\\d(?:\\s*[ap]m)?)$/i,'')
      .replace(/^[\\s·•]+|[\\s·•]+$/g,'').trim();
  };
  // Messenger renders some reactions as images. Only accept emoji labels, never avatar descriptions.
  const emojiLabel = /^(?=[\\p{Extended_Pictographic}\\p{Regional_Indicator}]|[#*0-9]\\uFE0F?\\u20E3)[\\p{Emoji}\\p{Emoji_Component}]+$/u;
  const scan = () => {
    timer = null;
    const links = conversationLinks();
    if (!links.length) return;
    const initial = !readyAt;
    if (initial) readyAt = Date.now() + 2500;
    let position = 0, bodies = 0, oldBodies = 0;
    for (const link of links) {
      const url = new URL(link.href, location.href);
      if (url.origin !== location.origin || !/^\\/messages\\/(?:e2ee\\/)?t\\/\\d{1,32}\\/?$/.test(url.pathname)) continue;
      const row = link.closest('[role="row"],[role="listitem"]') || link;
      const labels = [row, ...row.querySelectorAll('[aria-label]')].map(x => x.getAttribute('aria-label') || '');
      if (labels.some(s => /已關閉通知|已靜音|notifications off|muted/i.test(s))) continue;
      const unread = labels.some(s => /未讀|\\bunread\\b/i.test(s)) ||
        [...row.querySelectorAll('span[dir="auto"]')].some(x => Number(getComputedStyle(x).fontWeight) >= 600 &&
          (x.parentElement?.closest('a') === link) && x !== row.querySelector('span[dir="auto"]'));
      const clean = row.cloneNode(true);
      clean.querySelectorAll('time,abbr,[data-visualcompletion="ignore-dynamic"]').forEach(x => x.remove());
      let hasEmoji = false;
      clean.querySelectorAll('img[alt],img[aria-label],[role="img"][aria-label]').forEach(image => {
        const label = (image.getAttribute('alt') || image.getAttribute('aria-label') || '').trim();
        if (emojiLabel.test(label)) { image.replaceWith(label); hasEmoji = true; }
      });
      const preview = clean.textContent.trim().replace(/(?:[·•]\\s*)?(?:剛剛|現在|now|\\d+\\s*(?:分鐘|小時|天|週|秒|[smhdw])(?:前)?)$/i,'').trim();
      const key = url.pathname.replace(/\\/$/,'');
      const prev = rows.get(key);
      const name = tidy(clean.querySelector('span[dir="auto"],strong,bdi,[dir="auto"] > span')?.textContent || '');
      const visible = hasEmoji ? '' : tidy(row.innerText || '');
      const snippet = extract(visible,name) || extract(tidy(preview),name);
      if (snippet) bodies++;
      if (name && preview.startsWith(name) && preview.length > name.length) oldBodies++;
      const signature = snippet || preview;
      const changed = prev ? (!prev.unread || prev.preview !== signature) : (position === 0 && Date.now() >= readyAt);
      if (!initial && unread && changed && preview && !/^(?:你|You)[:：]/i.test(snippet)) {
        window.webkit.messageHandlers.row.postMessage({url:url.origin + url.pathname,
          name:name.slice(0,100), snippet:snippet.slice(0,500)});
      }
      rows.set(key,{unread,preview:signature});
      position++;
    }
    if (!sampled && position && Date.now() >= readyAt) {
      sampled = true;
      window.webkit.messageHandlers.row.postMessage({sample:String(position), bodies:String(bodies), prefix:String(oldBodies)});
    }
    while (rows.size > 500) rows.delete(rows.keys().next().value);
  };
  window.__messengerScan = () => { if (timer == null) scan(); };
  const watchRows = () => {
    scan();
    setTimeout(scan,4000);
    new MutationObserver(() => {
      if (timer == null) timer = setTimeout(scan, 250);
    }).observe(document.documentElement,{subtree:true,childList:true,characterData:true,attributes:true,attributeFilter:['aria-label','alt','href','class','style']});
  };
  const start = () => {
    watchRows();
    update();
    new MutationObserver(update).observe(document.head || document.documentElement,
      { subtree: true, childList: true, characterData: true });
    setInterval(readBell, 15000);
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start); else start();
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

/// Use Messenger's own header control so it also resizes the message area.
let toggleChatInfoJS = "window.__messengerToggleChatInfo?.() === true"

let chatInfoJS = """
(() => {
  if (location.protocol !== 'https:' || location.port || !\(Policy.hosts).includes(location.hostname)) return;
  const key = 'local.linchean.messenger-mac.chatInfoExpanded';
  const selector = '[aria-expanded][role="button"],button[aria-expanded]';
  const labels = /^(對話資料|对话资料|对话详情|Conversation information|Conversation info|Conversation details|Chat details)$/i;
  const matches = el => labels.test(el.getAttribute('aria-label'));
  function findButton() {
    if (!location.pathname.startsWith('/messages/')) return;
    for (const el of document.querySelectorAll(selector)) {
      if (matches(el) && el.getClientRects().length) return el;
    }
  }
  window.__messengerToggleChatInfo = () => {
    const button = findButton();
    if (!button) return false;
    button.click();
    return true;
  };

  // Each account has its own persistent WKWebsiteDataStore.
  let desired = null;
  try { desired = localStorage.getItem(key); } catch {}
  function remember(value) {
    desired = value;
    try { localStorage.setItem(key, value); } catch {}
  }
  // Capture both the title bar click and direct clicks before React updates aria-expanded.
  let restoring = false, lastAttempt = '', pending = false;
  document.addEventListener('click', event => {
    if (restoring || !location.pathname.startsWith('/messages/')) return;
    const button = event.target.closest?.(selector);
    if (!button || !matches(button)) return;
    lastAttempt = '';
    remember(String(button.getAttribute('aria-expanded') !== 'true'));
  }, true);

  function restore() {
    pending = false;
    const button = findButton();
    if (!button) return;
    const actual = button.getAttribute('aria-expanded');
    if (desired === null) remember(actual);
    if (actual === desired) {
      lastAttempt = '';
      return;
    }
    // Avoid repeated clicks while Messenger is still rendering the same state.
    if (lastAttempt === location.pathname) return;
    lastAttempt = location.pathname;
    restoring = true;
    try { button.click(); } finally { restoring = false; }
  }
  function schedule() {
    if (pending) return;
    pending = true;
    setTimeout(restore, 120);
  }
  new MutationObserver(schedule).observe(document.documentElement, {
    childList: true, subtree: true, attributes: true, attributeFilter: ['aria-expanded']
  });
  window.addEventListener('pageshow', schedule);
  schedule();
})();
"""
