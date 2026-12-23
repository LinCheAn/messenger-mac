import Foundation

// Shared by manual pins and automatic row notifications.
let bubblePortraitJS = """
(row => {
  const urls = [];
  const box = row?.getBoundingClientRect?.();
  if (box) for (const image of row.querySelectorAll('image,img')) {
    const r = image.getBoundingClientRect();
    if (r.width < 20 || r.width > 80 || Math.abs(r.height-r.width) > 4 ||
        r.left < box.left-2 || r.left-box.left > 76) continue;
    const url = image.href?.baseVal || image.currentSrc || image.src ||
                image.getAttribute('xlink:href') || image.getAttribute('href');
    if (!url?.startsWith('https://') || urls.includes(url)) continue;
    urls.push(url);
    if (urls.length === 2) break;
  }
  return {avatar:urls[0] || '', secondAvatar:urls[1] || ''};
})
"""

// Only collapse a separate thread list after the conversation has rendered.
let bubbleLayoutJS = """
(() => {
  if (location.protocol !== 'https:' || !\(Policy.hosts).includes(location.hostname)) return;
  // Keep overflow behavior intact, including momentum scrolling in nested lists.
  const style = document.createElement('style');
  style.textContent = `
    html, body, [data-mm-surface] { scrollbar-width: none !important; scrollbar-gutter: auto !important; }
    html[data-mm-chat], html[data-mm-chat] body {
      overflow: hidden !important; overscroll-behavior: none !important;
      margin: 0 !important; padding: 0 !important;
    }
    html::-webkit-scrollbar, body::-webkit-scrollbar,
    [data-mm-surface]::-webkit-scrollbar { display: none !important; width: 0 !important; height: 0 !important; }
    [data-mm-surface] {
      box-sizing: border-box !important;
      margin: 0 !important; padding: 0 !important;
      border-radius: 0 !important; border-width: 0 !important; box-shadow: none !important;
    }
    /* Stretch the chat card, not the message history or the composer. */
    [data-mm-card] {
      position: fixed !important; inset: 0 !important;
      width: auto !important; height: auto !important;
      max-width: none !important; max-height: none !important;
      min-width: 0 !important; min-height: 0 !important;
    }
    [data-mm-skip] { display: none !important; }
  `;
  (document.head || document.documentElement).appendChild(style);
  const surfaces = new Set();
  let card = null;
  // Messenger's keyboard shortcut past the list has nothing to skip here, and covers the chat title.
  const skipLabel = /^(跳到主要內容|跳至主要內容|跳到主要内容|跳转到主要内容|Skip to main content)$/i;
  function hideSkipButton() {
    for (const el of document.querySelectorAll('button,a,[role=button],[role=link]')) {
      if (skipLabel.test((el.getAttribute('aria-label') || el.textContent).trim()) &&
          !el.closest('[role=log],[role=grid]')) el.setAttribute('data-mm-skip','');
    }
  }
  function fillEdges(chat) {
    hideSkipButton();
    const next = new Set();
    const input = chat?.querySelector('[contenteditable=true],[role=textbox]');
    // Only flatten wrappers reaching all four edges. Leave the header, composer,
    // message scroller and the actual theme background alone.
    for (let el = input?.parentElement || chat; el && el !== document.documentElement; el = el.parentElement) {
      const r = el.getBoundingClientRect();
      if (el === document.body || el.matches('[role=log],[role=grid],[role=dialog],[contenteditable=true]')) continue;
      if (Math.abs(r.left) <= 64 && Math.abs(r.top) <= 32 &&
          Math.abs(innerWidth-r.right) <= 40 && Math.abs(innerHeight-r.bottom) <= 64) next.add(el);
    }
    // The innermost viewport-sized wrapper on the composer path includes both
    // header and history. Its siblings may still reserve a gutter in a flex row.
    const candidate = input && !input.closest('[role=dialog]') ? next.values().next().value || null : null;
    if (card !== candidate) {
      card?.removeAttribute('data-mm-card');
      card = candidate;
      card?.setAttribute('data-mm-card','');
      document.documentElement.toggleAttribute('data-mm-chat', !!card);
    }
    for (const el of surfaces) if (!next.has(el)) {
      el.removeAttribute('data-mm-surface');
      surfaces.delete(el);
    }
    for (const el of next) if (!surfaces.has(el)) {
      el.setAttribute('data-mm-surface','');
      surfaces.add(el);
    }
  }
  const visible = el => el && el.getBoundingClientRect().height > 80 && el.getBoundingClientRect().width > 100;
  const findChat = () => [...document.querySelectorAll('main,[role=main]')].find(el =>
    visible(el) && el.querySelector('[contenteditable=true],[role=log],[role=grid]'));
  let pending = false, restored = false, stableChat = null;
  // Both the layout observer and the native readiness probe use this one owner
  // for list visibility. Some responsive layouts require the list to stay mounted.
  function layoutChat(chat) {
    fillEdges(chat);
    if (restored) {
      const stable = stableChat === chat;
      stableChat = chat;
      return stable;
    }
    for (const nav of document.querySelectorAll('[role=navigation]')) {
      if (!visible(nav) || nav.contains(chat) || chat.contains(nav) ||
          !nav.querySelector('a[href*="/messages/t/"],a[href*="/messages/e2ee/t/"]')) continue;
      const old = nav.style.getPropertyValue('display');
      const priority = nav.style.getPropertyPriority('display');
      nav.style.setProperty('display','none','important');
      schedule();
      setTimeout(() => {
        if (!findChat()) {
          restored = true;
          nav.style.setProperty('display', old, priority);
        }
      }, 350);
      return false;
    }
    return true;
  }
  window.__mmBubbleReady = chat => {
    if (!chat) { stableChat = null; return false; }
    return layoutChat(chat);
  };
  function update() {
    pending = false;
    // The photo viewer hides the chat without unmounting it. Keep its layout: unfilling and refilling
    // the window on return resizes the history, and WebKit then paints and scrolls it out of place.
    if (card?.isConnected && !card.getClientRects().length) return;
    const chat = findChat();
    const composer = document.querySelector('[contenteditable=true][role=textbox]');
    if (chat && !restored) layoutChat(chat);
    else if (chat || composer) fillEdges(chat || composer.parentElement);
    else if (surfaces.size || card) fillEdges(null);
  }
  function schedule() {
    if (!pending) { pending = true; setTimeout(update,180); }
  }
  window.addEventListener('resize', schedule);
  new MutationObserver(schedule).observe(document.documentElement,{childList:true,subtree:true});
  update();
})();
"""


// Switches chats inside a loaded bubble page through Facebook's own router.
let chatSwitchJS = """
(() => {
  if (location.protocol !== 'https:' || !\(Policy.hosts).includes(location.hostname)) return;
  const id = p => p.match(/^\\/messages\\/(?:e2ee\\/)?t\\/(\\d{1,32})\\/?$/)?.[1] || '';
  const tidy = t => (t || '').replace(/[\\u200b\\u200e\\u200f\\u202a-\\u202e\\u2066-\\u2069\\ufeff]/g, '').replace(/\\s+/g, ' ').trim();
  const shown = el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
  const lists = '[role=log],[role=grid],[role=row]';
  const composer = m => m?.querySelector('[contenteditable=true][role=textbox]');
  const chat = () => [...document.querySelectorAll('main,[role=main]')].find(m => shown(m) && (composer(m) || m.querySelector('[role=log]')));
  const nameOf = a => tidy((a.closest('[role=row],[role=listitem]') || a)
    .querySelector('span[dir=auto],strong,bdi,[dir=auto] > span')?.textContent);
  const history = m => m ? [...m.querySelectorAll('[dir=auto]')]
    .filter(el => el.closest(lists) && !el.closest('[contenteditable],[role=navigation]') && tidy(el.textContent)) : [];
  let old = [], name = '';
  window.__mmSwitch = {
    // Records what the outgoing chat shows, then lets the router handle the click.
    go: target => {
      if (id(location.pathname) === target) return 'same';
      const link = [...document.links].find(a => a.origin === location.origin && id(a.pathname) === target && nameOf(a));
      if (!link) return 'missing';
      name = nameOf(link);
      old = history(chat()).map(el => [el, tidy(el.textContent)]);
      link.click();
      return 'clicked';
    },
    // The URL changes while the outgoing chat is still on screen. Accept the new chat only once
    // its name is in the header and nothing of the old history is left.
    arrived: target => {
      // A new document: the click became an ordinary page load, so nothing old can remain.
      if (!name) return 'reloaded';
      const m = chat();
      if (!m || id(location.pathname) !== target || !history(m).length) return '';
      if (old.some(([el, t]) => el.isConnected && tidy(el.textContent) === t)) return '';
      const top = m.getBoundingClientRect().top;
      if (![...m.querySelectorAll('h1,h2,h3,[role=heading],a,span')].some(el => tidy(el.textContent) === name && shown(el) &&
          el.getBoundingClientRect().top - top < 90 && !el.closest(lists + ',[role=navigation]'))) return '';
      old = [];
      return 'switched';
    },
    // Anything uncertain counts as a draft, so the page stays with its chat.
    clean: () => {
      const m = chat(), input = composer(m);
      if (!m) return false;
      if (!input) return true;
      if (tidy(input.innerText) || input.querySelector('img,video')) return false;
      if ([...m.querySelectorAll('input[type=file]')].some(i => i.files.length)) return false;
      let area = input;
      while (area.parentElement && area.parentElement !== m && !area.parentElement.querySelector('[role=log],[role=grid]')) area = area.parentElement;
      return !area.querySelector('[src^="blob:"],[style*="blob:"]');
    }
  };
})();
"""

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
          ...\(bubblePortraitJS)(row),
          name:name.slice(0,100), snippet:snippet.slice(0,500)});
      }
      if (prev?.unread && !unread) window.webkit.messageHandlers.bubbleRead?.postMessage(url.origin + url.pathname);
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
/* The photo viewer centers its close button and toolbar in the top bar's height. */
[role="dialog"]:not([role="log"] *) { --header-height: 56px !important; }
/* Its own close button is transparent, because the hidden top bar draws the visible one. */
[role="dialog"] > div:has(> [role="button"]:is([aria-label="關閉"], [aria-label="关闭"], [aria-label="Close"])) { opacity: 1 !important; }
[role="dialog"]:not([role="log"] *) a[aria-label="Facebook"] { display: none !important; }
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
  // Facebook forces a viewport scrollbar even for fractional zoom rounding.
  // Only suppress that track when the document has no meaningful vertical travel.
  const root = document.documentElement;
  const style = document.createElement('style');
  style.textContent = 'html[data-mm-fit] { overflow-y: hidden !important; scrollbar-gutter: auto !important; }';
  style.textContent += `
    [data-mm-wide] { min-width: var(--mm-width) !important; }
    [data-mm-tall] { min-height: var(--mm-height) !important; }
    [data-mm-thread] {
      margin: 0 !important; padding: 0 !important;
      border-radius: 0 !important; box-shadow: none !important;
    }
  `;
  (document.head || root).appendChild(style);
  let wrappers = new Set();
  function fitThread(messages) {
    for (const el of wrappers) {
      for (const [attr, prop] of [['data-mm-wide','--mm-width'],['data-mm-tall','--mm-height']]) {
        if (el.hasAttribute(attr)) {
          el.removeAttribute(attr);
          el.style.removeProperty(prop);
        }
      }
    }
    const next = new Set();
    const input = messages && document.querySelector('[contenteditable=true][role=textbox]:not([role=dialog] *)');
    // Follow only the full-height conversation column. Stop at the split
    // containing the thread list so its spacing and width stay independent.
    let width = 0;
    for (let el = input?.parentElement; el && el !== document.body; el = el.parentElement) {
      const r = el.getBoundingClientRect();
      if (r.width < 200 || Math.abs(r.top) > 32 || Math.abs(innerHeight-r.bottom) > 64) continue;
      if (width && r.width > width + 64) break;
      width = r.width;
      next.add(el);
    }
    for (const el of wrappers) if (!next.has(el)) el.removeAttribute('data-mm-thread');
    for (const el of next) if (!wrappers.has(el)) el.setAttribute('data-mm-thread','');
    wrappers = next;
    // Work from the split inward so children can stretch naturally first.
    // A fixed size or padding on the split can still leave a short column.
    for (const el of [...next].reverse()) {
      const r = el.getBoundingClientRect();
      const right = root.clientWidth - r.right, bottom = innerHeight - r.bottom;
      if (right > 1 && right <= 64) {
        el.style.setProperty('--mm-width', (root.clientWidth - r.left) + 'px');
        el.setAttribute('data-mm-wide', '');
      }
      if (bottom > 1 && bottom <= 64) {
        el.style.setProperty('--mm-height', (innerHeight - r.top) + 'px');
        el.setAttribute('data-mm-tall', '');
      }
    }
  }
  function updateOuterScrollbars() {
    const messages = location.pathname === '/messages' || location.pathname.startsWith('/messages/');
    root.toggleAttribute('data-mm-fit', messages && root.scrollHeight <= root.clientHeight + 3);
    fitThread(messages);
  }
  updateOuterScrollbars();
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
    updateOuterScrollbars();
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
  window.addEventListener('popstate', schedule);
  window.addEventListener('resize', schedule);
  schedule();
})();
"""
