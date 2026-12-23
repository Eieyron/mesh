import Foundation

/// Encodes a Swift string as a JavaScript string literal.
func jsString(_ s: String) -> String {
    guard let data = try? JSONEncoder().encode(s), let lit = String(data: data, encoding: .utf8) else { return "\"\"" }
    return lit
}

enum Scripts {
    /// Injected at document start into every page.
    static let bootstrap = #"""
    (() => {
      if (window.__meshLoaded) return;
      window.__meshLoaded = true;
      const handlers = (window.webkit && window.webkit.messageHandlers) || {};
      const notify = handlers.notify;
      const native = handlers.mesh;
      const sleep = ms => new Promise(r => setTimeout(r, ms));

      // ---- Styles (theme, sidebar, private mode, custom CSS) ----
      window.__meshSetStyle = css => {
        let el = document.getElementById('mesh-style');
        if (!el) {
          el = document.createElement('style');
          el.id = 'mesh-style';
        }
        el.textContent = css;
        // Keep our sheet last so it wins over Facebook's.
        const parent = document.head || document.documentElement;
        if (parent && el.parentNode !== parent) parent.appendChild(el);
      };
      new MutationObserver(() => {
        const el = document.getElementById('mesh-style');
        if (el && document.head && el.parentNode !== document.head) document.head.appendChild(el);
      }).observe(document.documentElement, {childList: true});

      // ---- Light / dark: follow the window's appearance (set natively), not Facebook's setting ----
      const dark = matchMedia('(prefers-color-scheme: dark)');
      const applyMode = () => {
        const h = document.documentElement;
        if (!h) return;
        const want = dark.matches ? '__fb-dark-mode' : '__fb-light-mode';
        const other = dark.matches ? '__fb-light-mode' : '__fb-dark-mode';
        if (!h.classList.contains(want) || h.classList.contains(other)) {
          h.classList.remove(other);
          h.classList.add(want);
        }
      };
      applyMode();
      dark.addEventListener('change', applyMode);
      new MutationObserver(applyMode).observe(document.documentElement, {attributes: true, attributeFilter: ['class']});

      // ---- Keep Mesh to Messages: other Facebook pages open in the browser ----
      const allowedPath = p => /^\/(messages|login|checkpoint|two_step_verification|two_factor|recover|auth|dialog|privacy|cookie|logout|groupcall|videocall|rtc|ajax|confirmemail|security)(\/|$|\.php)/.test(p);
      const isFacebook = h => /(^|\.)(facebook|messenger)\.com$/.test(h);
      document.addEventListener('click', e => {
        const a = e.target && e.target.closest && e.target.closest('a[href]');
        if (!a || !native) return;
        let u;
        try { u = new URL(a.getAttribute('href'), location.href); } catch (_) { return; }
        if (!/^https?:$/.test(u.protocol) || !isFacebook(u.hostname) || allowedPath(u.pathname)) return;
        e.preventDefault();
        e.stopImmediatePropagation();
        native.postMessage({open: u.href});
      }, true);
      // Facebook's single-page navigation doesn't reach the native app; bounce back if it leaves Messages.
      const guard = () => {
        if (isFacebook(location.hostname) && (location.pathname === '/' || location.pathname === '/home.php')) {
          location.replace('/messages/');
        }
      };
      for (const fn of ['pushState', 'replaceState']) {
        const orig = history[fn];
        history[fn] = function (...args) { const r = orig.apply(this, args); setTimeout(guard, 0); return r; };
      }
      addEventListener('popstate', guard);

      // ---- Notifications bridge: web Notification API -> native macOS notifications ----
      if (notify) {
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
            notify.postMessage({id: this.id, title: this.title, body: this.body, silent: !!options.silent});
          }
          close() { live.delete(this.id); notify.postMessage({close: this.id}); }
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
      const CHAT_LINK = 'a[href*="/messages/t/"], a[href*="/messages/e2ee/t/"], a[href^="/t/"], a[href^="/e2ee/t/"]';
      const conversations = () => {
        const seen = new Set();
        return Array.from(document.querySelectorAll(CHAT_LINK))
          .filter(a => a.offsetParent !== null && !a.closest('[role="main"]'))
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
      // Returns 'sent', 'drafted' (typed but not sent, because the chat couldn't be confirmed) or 'failed'.
      const composer = () => document.querySelector('[role="main"] [contenteditable="true"][role="textbox"]');
      window.__meshReply = async (id, title, message) => {
        const before = location.pathname;
        window.__meshNotificationClick && window.__meshNotificationClick(id);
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

      // ---- Troubleshooting: page structure without any message text ----
      window.__meshDump = () => {
        const cs = getComputedStyle(document.documentElement);
        const vars = {};
        for (const sheet of document.styleSheets) {
          let rules; try { rules = sheet.cssRules; } catch (_) { continue; }
          for (const r of rules) {
            if (!r.style) continue;
            for (const p of r.style) if (p.startsWith('--') && !(p in vars)) vars[p] = cs.getPropertyValue(p).trim();
          }
        }
        const redact = s => s && s.replace(/\d{4,}/g, '<id>');
        const nodes = [];
        const KEEP = new Set(['A', 'H1', 'H2', 'H3', 'MAIN', 'NAV', 'HEADER', 'INPUT', 'TEXTAREA', 'BUTTON', 'IMG', 'svg']);
        const walk = (el, depth) => {
          if (depth > 45 || nodes.length > 5000) return;
          const role = el.getAttribute && el.getAttribute('role');
          const r = el.getBoundingClientRect();
          const st = getComputedStyle(el);
          const bubble = el.closest('[role="main"]') && parseFloat(st.borderRadius) >= 10
            && st.backgroundColor !== 'rgba(0, 0, 0, 0)' && r.height > 20;
          if ((role || KEEP.has(el.tagName) || el.isContentEditable && el.getAttribute('contenteditable') === 'true' || bubble)
              && r.width > 0 && r.height > 0) {
            const inChat = el.closest('[role="row"], [role="gridcell"], [role="listitem"], [role="article"]');
            const label = el.getAttribute('aria-label');
            nodes.push({
              d: depth, tag: el.tagName.toLowerCase(), role: role || undefined,
              label: !inChat && label && label.length <= 40 ? label : undefined,
              href: el.tagName === 'A' ? redact(el.getAttribute('href')) : undefined,
              box: [r.x, r.y, r.width, r.height].map(Math.round),
              bg: st.backgroundColor !== 'rgba(0, 0, 0, 0)' ? st.backgroundColor : undefined,
              color: bubble ? st.color : undefined,
              radius: bubble ? st.borderRadius : undefined,
              bubble: bubble || undefined,
            });
          }
          for (const c of el.children) walk(c, depth + 1);
        };
        walk(document.body, 0);
        return JSON.stringify({
          path: redact(location.pathname), htmlClass: document.documentElement.className,
          viewport: [innerWidth, innerHeight], vars, nodes,
        }, null, 1);
      };
    })();
    """#

    // MARK: - Theme

    /// Warm, minimal palette inspired by Claude's apps. Works by overriding Facebook's own CSS
    /// variables (stable names) rather than its generated class names (which change constantly).
    static let themeCSS = """
    /* ===== Mesh theme ===== */
    :root, .__fb-light-mode {
      --mesh-bg: #FAF9F5;
      --mesh-sidebar: #F4F2EC;
      --mesh-surface: #FFFFFF;
      --mesh-raised: #F0EEE6;
      --mesh-text: #1F1E1C;
      --mesh-text-2: #6F6D66;
      --mesh-border: #E7E4DA;
      --mesh-hover: rgba(31, 30, 28, 0.05);
      --mesh-active: rgba(31, 30, 28, 0.08);
      --mesh-accent: #C96442;
      --mesh-accent-soft: rgba(201, 100, 66, 0.12);
      --mesh-on-accent: #FFFFFF;
    }
    .__fb-dark-mode, :root.__fb-dark-mode {
      --mesh-bg: #262624;
      --mesh-sidebar: #1F1E1D;
      --mesh-surface: #30302E;
      --mesh-raised: #393937;
      --mesh-text: #F4F3EE;
      --mesh-text-2: #A8A59C;
      --mesh-border: #3A3935;
      --mesh-hover: rgba(255, 255, 255, 0.05);
      --mesh-active: rgba(255, 255, 255, 0.08);
      --mesh-accent: #D97757;
      --mesh-accent-soft: rgba(217, 119, 87, 0.16);
      --mesh-on-accent: #FFFFFF;
    }

    :root, .__fb-light-mode, .__fb-dark-mode {
      --web-wash: var(--mesh-bg) !important;
      --wash: var(--mesh-bg) !important;
      --surface-background: var(--mesh-bg) !important;
      --nav-bar-background: var(--mesh-bg) !important;
      --messenger-card-background: var(--mesh-bg) !important;
      --card-background: var(--mesh-surface) !important;
      --card-background-flat: var(--mesh-surface) !important;
      --popover-background: var(--mesh-surface) !important;
      --comment-background: var(--mesh-raised) !important;
      --input-background: var(--mesh-raised) !important;
      --secondary-button-background: var(--mesh-raised) !important;
      --primary-text: var(--mesh-text) !important;
      --secondary-text: var(--mesh-text-2) !important;
      --placeholder-text: var(--mesh-text-2) !important;
      --primary-icon: var(--mesh-text) !important;
      --secondary-icon: var(--mesh-text-2) !important;
      --divider: var(--mesh-border) !important;
      --media-inner-border: var(--mesh-border) !important;
      --hover-overlay: var(--mesh-hover) !important;
      --press-overlay: var(--mesh-active) !important;
      --accent: var(--mesh-accent) !important;
      --blue-link: var(--mesh-accent) !important;
      --primary-button-background: var(--mesh-accent) !important;
      --primary-button-text: var(--mesh-on-accent) !important;
      --primary-deemphasized-button-background: var(--mesh-accent-soft) !important;
      --primary-deemphasized-button-text: var(--mesh-accent) !important;
      --scroll-thumb: rgba(128, 128, 128, 0.35) !important;
      --header-height: 0px !important;          /* Facebook's top bar is removed below */
    }

    html, body { background: var(--mesh-bg) !important; }
    body, input, textarea, button, [contenteditable="true"] {
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif !important;
      -webkit-font-smoothing: antialiased;
    }
    /* Serif headings ("Chats"), a quiet Claude-like touch. */
    h1, h1 span {
      font-family: ui-serif, "New York", Georgia, serif !important;
      font-weight: 500 !important;
      letter-spacing: -0.01em !important;
    }

    /* Chat list: soft rounded rows, accent marker on the open chat. */
    a[href*="/messages/t/"], a[href*="/messages/e2ee/t/"] { border-radius: 10px !important; }
    a[aria-current="page"][href*="/t/"] { background: var(--mesh-active) !important; }

    /* Composer: pill with a hairline border. */
    [role="main"] [contenteditable="true"][role="textbox"] { caret-color: var(--mesh-accent); }

    /* Thin, quiet scrollbars. */
    ::-webkit-scrollbar { width: 8px; height: 8px; }
    ::-webkit-scrollbar-thumb { background: rgba(128, 128, 128, 0.28); border-radius: 8px; }
    ::-webkit-scrollbar-track { background: transparent; }
    """

    // MARK: - Facebook removal

    /// Hides everything that isn't messaging.
    static let messagesOnlyCSS = """
    /* ===== Mesh: Messages only ===== */
    [role="banner"] { display: none !important; }                       /* Facebook top bar */
    a[href*="/marketplace"], a[href^="/groups"], a[href*="/stories"],
    a[href*="/gaming"], a[href*="/watch"], a[href*="/communities"],
    [aria-label="Marketplace"], [aria-label="Communities"], [aria-label="Stories"],
    [aria-label="See all in Messenger"], [aria-label="Open Messenger"] { display: none !important; }
    """

    static let hideSidebarCSS = """
    /* Mesh: hide chat list */
    [role="navigation"]:has(a[href*="/messages/t/"]),
    [role="navigation"]:has(a[href*="/messages/e2ee/t/"]) { display: none !important; }
    """

    static let privateModeCSS = """
    /* Mesh: private mode — blur until hover */
    a[href*="/messages/t/"], a[href*="/messages/e2ee/t/"],
    [role="main"] [role="row"] { filter: blur(7px) !important; transition: filter .12s ease; }
    a[href*="/messages/t/"]:hover, a[href*="/messages/e2ee/t/"]:hover,
    [role="main"] [role="row"]:hover { filter: none !important; }
    """

    static let customCSSTemplate = """
    /*
      Mesh custom CSS.
      Anything here is applied on top of Mesh's theme. Save the file and switch
      back to Mesh to see changes (or use View → Reload Custom CSS).

      The theme colours are CSS variables you can override, e.g.:
      :root, .__fb-light-mode { --mesh-accent: #3B82F6; }
      .__fb-dark-mode { --mesh-bg: #1A1A1A; }
    */

    """
}
