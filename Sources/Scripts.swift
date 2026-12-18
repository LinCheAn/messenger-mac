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
  const start = () => {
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
