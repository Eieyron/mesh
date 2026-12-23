import Foundation

/// Encodes a Swift string as a JavaScript string literal.
func jsString(_ s: String) -> String {
    guard let data = try? JSONEncoder().encode(s), let lit = String(data: data, encoding: .utf8) else { return "\"\"" }
    return lit
}

enum Scripts {
    /// Injected at document start into every Messenger page.
    static let bootstrap = #"""
    (() => {
      if (window.__meshLoaded) return;
      window.__meshLoaded = true;
      const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.notify;
      const sleep = ms => new Promise(r => setTimeout(r, ms));

      // ---- Styles (sidebar, private mode, custom CSS) ----
      window.__meshSetStyle = css => {
        let el = document.getElementById('mesh-style');
        if (!el) {
          el = document.createElement('style');
          el.id = 'mesh-style';
          (document.head || document.documentElement).appendChild(el);
        }
        el.textContent = css;
      };

      // ---- Notifications bridge: web Notification API -> native macOS notifications ----
      if (handler) {
        let nextId = 1;
        const live = new Map();
        const text = v => v == null ? '' : typeof v === 'string' ? v
          : (v.props && v.props.content ? String(v.props.content[0]) : String(v));

        class MeshNotification extends EventTarget {
          constructor(title, options = {}) {
            super();
            this.id = nextId++;
            this.title = text(title);
            this.body = text(options.body);
            this.tag = options.tag || '';
            this.data = options.data;
            this.onclick = null; this.onclose = null; this.onshow = null; this.onerror = null;
            live.set(this.id, this);
            handler.postMessage({id: this.id, title: this.title, body: this.body, silent: !!options.silent});
          }
          close() { live.delete(this.id); handler.postMessage({close: this.id}); }
          static get permission() { return 'granted'; }
          static requestPermission(cb) { if (cb) cb('granted'); return Promise.resolve('granted'); }
        }

        window.__meshNotificationClick = id => {
          const n = live.get(id);
          if (!n) return false;
          const ev = new Event('click');
          if (typeof n.onclick === 'function') n.onclick(ev);
          n.dispatchEvent(ev);
          return true;
        };

        Object.defineProperty(window, 'Notification', {value: MeshNotification, writable: true, configurable: true});
        if (window.ServiceWorkerRegistration) {
          ServiceWorkerRegistration.prototype.showNotification = function (t, o) {
            new MeshNotification(t, o); return Promise.resolve();
          };
        }
        if (navigator.permissions && navigator.permissions.query) {
          const query = navigator.permissions.query.bind(navigator.permissions);
          navigator.permissions.query = d => (d && d.name === 'notifications')
            ? Promise.resolve({state: 'granted', onchange: null}) : query(d);
        }
      }

      // ---- Conversation navigation ----
      const conversations = () => {
        const seen = new Set();
        return Array.from(document.querySelectorAll('[role="navigation"] a[href*="/t/"]'))
          .filter(a => a.offsetParent !== null)
          .filter(a => { const h = a.getAttribute('href'); if (seen.has(h)) return false; seen.add(h); return true; });
      };
      window.__meshJump = n => { const l = conversations(); if (l[n]) l[n].click(); };
      window.__meshCycle = delta => {
        const l = conversations();
        if (!l.length) return;
        let i = l.findIndex(a => a.getAttribute('aria-current') === 'page'
          || location.pathname === new URL(a.href, location.href).pathname);
        i = i < 0 ? 0 : (i + delta + l.length) % l.length;
        l[i].click();
      };

      // ---- Reply from a notification ----
      // Returns 'sent', 'drafted' (text typed but not sent, because we couldn't confirm the chat) or 'failed'.
      const composer = () => document.querySelector('[role="main"] [contenteditable="true"][role="textbox"]');
      window.__meshReply = async (id, title, message) => {
        const before = location.pathname;
        window.__meshNotificationClick(id);
        let box = null;
        for (let i = 0; i < 20; i++) {
          await sleep(150);
          if (location.pathname !== before || i >= 6) { box = composer(); if (box) break; }
        }
        if (!box) return 'failed';
        const header = ((document.querySelector('[role="main"]') || {}).innerText || '').slice(0, 300);
        const verified = location.pathname !== before || (title && header.includes(title));
        box.focus();
        document.execCommand('insertText', false, message);
        if (!verified) return 'drafted';
        await sleep(80);
        const opts = {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true};
        box.dispatchEvent(new KeyboardEvent('keydown', opts));
        await sleep(400);
        return (box.innerText || '').trim() === '' ? 'sent' : 'drafted';
      };
    })();
    """#

    static let hideSidebarCSS = """
    /* Mesh: hide sidebar */
    [role="navigation"] { display: none !important; }
    """

    static let privateModeCSS = """
    /* Mesh: private mode — blur until hover */
    [role="navigation"] [role="row"],
    [role="navigation"] [role="listitem"],
    [role="main"] [role="row"] { filter: blur(7px) !important; transition: filter .12s ease; }
    [role="navigation"] [role="row"]:hover,
    [role="navigation"] [role="listitem"]:hover,
    [role="main"] [role="row"]:hover { filter: none !important; }
    """

    static let customCSSTemplate = """
    /*
      Mesh custom CSS.
      Anything here is applied to the Messenger page. Save the file and switch
      back to Mesh to see changes (or use View → Reload Custom CSS).

      Example — make the message text slightly larger:
      [role="main"] [role="row"] { font-size: 15px; }
    */

    """
}
