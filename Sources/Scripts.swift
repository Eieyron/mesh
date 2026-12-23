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
      const allowedPath = p => /^\/marketplace\/(inbox|t)(\/|$)/.test(p) || /^\/(messages|login|checkpoint|two_step_verification|two_factor|recover|auth|dialog|privacy|cookie|logout|groupcall|videocall|rtc|ajax|confirmemail|security)(\/|$|\.php)/.test(p);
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
          // Only real threads in the chat list ("/messages/t/<id>/"), not the "Chats" heading link ("/messages/t/").
          .filter(a => /\/t\/[^/?#]+/.test(a.getAttribute('href') || '') && a.closest('[role="row"]'))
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

      // ---- Sections (rail): Chats, Marketplace chats, Message requests, Archived chats ----
      const menuItem = re => Array.from(document.querySelectorAll('[role="menuitem"], [role="menu"] a, [role="menu"] [role="button"]'))
        .find(m => re.test((m.innerText || '').trim()));
      const pickFromSettingsMenu = async re => {
        const btn = document.querySelector('[aria-label="Settings, help and more"]');
        if (!btn) return false;
        btn.click();
        for (let i = 0; i < 15; i++) {
          await sleep(80);
          const item = menuItem(re);
          if (item) { item.click(); return true; }
        }
        const seen = Array.from(document.querySelectorAll('[role="menuitem"]')).map(m => (m.innerText || '').trim().slice(0, 30));
        document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true}));
        window.__meshLastMenu = seen;
        return false;
      };
      // Leave any sub-panel (requests, archive, marketplace) and return to the main chat list.
      const backToChats = async () => {
        let moved = false;
        for (let i = 0; i < 3; i++) {
          const list = threadList();
          const back = list && Array.from(list.querySelectorAll('[aria-label]'))
            .find(b => /^(back|go back)$/i.test(b.getAttribute('aria-label')) && b.getBoundingClientRect().width > 0
                       && b.getBoundingClientRect().left >= 0);
          if (!back) break;
          back.click();
          moved = true;
          await sleep(450);
        }
        return moved;
      };
      const marketplaceRow = () => Array.from(document.querySelectorAll('[aria-label="Thread list"] [role="row"]'))
        .find(row => !row.querySelector('a[href*="/t/"]') && /^marketplace\b/i.test((row.textContent || '').trim()));
      window.__meshOpenSettingsMenu = () => {
        const btn = document.querySelector('[aria-label="Settings, help and more"]');
        if (btn) btn.click();
        return !!btn;
      };
      window.__meshSection = async name => {
        if (name !== 'chats') await backToChats();
        if (name === 'chats') {
          if (await backToChats()) return 'back';
          if (!/^\/messages\/(t\/|e2ee\/t\/)?/.test(location.pathname) || /requests|archived|marketplace/.test(location.pathname)) {
            location.assign('/messages/');
            return 'navigate';
          }
          return 'already';
        }
        if (name === 'requests') {
          if (await pickFromSettingsMenu(/^(message )?requests$/i)) return 'menu';
          return 'missing menu=' + JSON.stringify(window.__meshLastMenu || []);
        }
        if (name === 'archived') {
          if (await pickFromSettingsMenu(/^archived (chats|messages)$/i)) return 'menu';
          return 'missing menu=' + JSON.stringify(window.__meshLastMenu || []);
        }
        if (name === 'marketplace') {
          // The list only renders rows near the visible area, so scroll until the folder row exists.
          let row = marketplaceRow();
          if (!row) {
            const grid = threadList().querySelector('[role="grid"]');
            let scroller = grid;
            while (scroller && scroller !== document.body && scroller.scrollHeight <= scroller.clientHeight + 4) scroller = scroller.parentElement;
            if (scroller && scroller !== document.body) {
              const start = scroller.scrollTop;
              for (let i = 0; i < 40 && !row; i++) {
                scroller.scrollTop += scroller.clientHeight * 0.8;
                await sleep(200);
                row = marketplaceRow();
                if (scroller.scrollTop + scroller.clientHeight >= scroller.scrollHeight - 2) { await sleep(500); row = marketplaceRow(); if (!row) break; }
              }
              if (!row) scroller.scrollTop = start;
            }
          }
          if (row) {
            const parts = Array.from(row.querySelectorAll('*')).filter(e => e.getAttribute('role') || e.hasAttribute('tabindex'))
              .map(e => `${e.tagName.toLowerCase()}:${e.getAttribute('role') || ''}:${e.getAttribute('tabindex') || ''}`).slice(0, 12);
            const target = row.querySelector('[role="link"], [role="button"], [tabindex="0"]') || row;
            row.style.removeProperty('display');            // must be rendered to receive the click
            target.click();
            await sleep(500);
            return 'row parts=' + JSON.stringify(parts);
          }
          if (await pickFromSettingsMenu(/^marketplace$/i)) return 'menu';
          return 'missing menu=' + JSON.stringify(window.__meshLastMenu || []);
        }
        return 'unknown';
      };
      // Tell the native rail which section is showing (from the chat list heading, a UI label).
      let lastSection = '';
      const reportSection = () => {
        if (!native) return;
        const h = document.querySelector('[aria-label="Thread list"] h1');
        const title = ((h && h.textContent) || '').trim().toLowerCase();
        const section = /request/.test(title) ? 'requests' : /archive/.test(title) ? 'archived'
          : /marketplace/.test(title) || /marketplace/.test(location.pathname) ? 'marketplace' : 'chats';
        if (section !== lastSection) { lastSection = section; native.postMessage({section}); }
      };

      // ---- Mark all as read ----
      const threadList = () => document.querySelector('[role="navigation"][aria-label="Thread list"]')
        || Array.from(document.querySelectorAll('[role="navigation"]')).find(n => n.querySelector('a[href*="/messages/t/"]'))
        || document;
      const labelled = (root, re) => Array.from(root.querySelectorAll('[aria-label]')).find(b => re.test(b.getAttribute('aria-label')));
      const isUnread = row => {
        const bold = Array.from(row.querySelectorAll('span[dir="auto"]')).filter(s => parseInt(getComputedStyle(s).fontWeight) >= 600);
        return bold.length > 1 || !!labelled(row, /^mark as read/i);
      };
      window.__meshMarkAllRead = async () => {
        const rows = Array.from(threadList().querySelectorAll('[role="row"]'));
        let done = 0;
        for (const row of rows) {
          if (!isUnread(row)) continue;
          const direct = labelled(row, /^mark as read/i);
          if (direct) { direct.click(); done++; await sleep(150); continue; }
          row.dispatchEvent(new MouseEvent('mouseover', {bubbles: true}));
          await sleep(80);
          const more = labelled(row, /^more options/i) || row.querySelector('[aria-haspopup="menu"]');
          if (!more) continue;
          more.click();
          let item = null;
          for (let i = 0; i < 12 && !item; i++) {
            await sleep(80);
            item = Array.from(document.querySelectorAll('[role="menuitem"]'))
              .find(m => /^mark as read$/i.test((m.innerText || '').trim()));
          }
          if (item) { item.click(); done++; }
          else document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true}));
          await sleep(150);
        }
        return done;
      };

      // ---- Tidy-ups that need text matching (CSS can't select by text) ----
      const HIDE_TABS = /^communities\b/i;
      const tidy = () => {
        for (const tab of document.querySelectorAll('[role="tab"]')) {
          if (HIDE_TABS.test((tab.innerText || '').trim())) {
            tab.style.setProperty('display', 'none', 'important');
            const holder = tab.parentElement && tab.parentElement.parentElement;
            if (holder && holder.parentElement && holder.parentElement.getAttribute('role') === 'tablist') {
              holder.style.setProperty('display', 'none', 'important');
            }
          }
        }
        // Marketplace conversations folder in the chat list (no thread link, titled "Marketplace").
        for (const row of document.querySelectorAll('[aria-label="Thread list"] [role="row"]')) {
          if (!row.querySelector('a[href*="/t/"]') && /^marketplace\b/i.test((row.innerText || '').trim())) {
            row.style.setProperty('display', 'none', 'important');
          }
        }
        for (const input of document.querySelectorAll('input[role="combobox"][placeholder="Search Messenger"]')) {
          input.placeholder = 'Search';
        }
      };
      let tidyQueued = false;
      new MutationObserver(() => {
        if (tidyQueued) return;
        tidyQueued = true;
        requestAnimationFrame(() => { tidyQueued = false; tidy(); reportSection(); });
      }).observe(document.documentElement, {childList: true, subtree: true});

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
        const isText = el => el.tagName === 'SPAN' && el.getAttribute('dir') === 'auto';
        const walk = (el, depth) => {
          if (depth > 45 || nodes.length > 5000) return;
          const role = el.getAttribute && el.getAttribute('role');
          const r = el.getBoundingClientRect();
          const st = getComputedStyle(el);
          const bubble = el.closest('[role="main"]') && parseFloat(st.borderRadius) >= 10
            && st.backgroundColor !== 'rgba(0, 0, 0, 0)' && r.height > 20;
          const sized = el.tagName === 'DIV' && el.style && (el.style.width || el.style.height);
          if ((role || KEEP.has(el.tagName) || isText(el) || sized || el.isContentEditable && el.getAttribute('contenteditable') === 'true' || bubble)
              && r.width > 0 && r.height > 0) {
            const inChat = el.closest('[role="row"], [role="gridcell"], [role="listitem"], [role="article"], a[href*="/t/"], [role="main"]');
            const rawLabel = el.getAttribute('aria-label');
            // Inside chats, keep only UI-control labels, and cut names ("More options for Jane" -> "More options").
            const label = !inChat ? rawLabel
              : (rawLabel && /^(more options|mark as|menu|options|mute|archive|delete|unread|read|actions)/i.test(rawLabel)
                  ? rawLabel.split(/ for | with /i)[0] : undefined);
            nodes.push({
              d: depth, tag: el.tagName.toLowerCase(), role: role || undefined,
              label: label && label.length <= 40 ? label : undefined,
              popup: el.getAttribute('aria-haspopup') || undefined,
              selected: el.getAttribute('aria-selected') || undefined,
              href: el.tagName === 'A' ? redact(el.getAttribute('href')) : undefined,
              box: [r.x, r.y, r.width, r.height].map(Math.round),
              bg: st.backgroundColor !== 'rgba(0, 0, 0, 0)' ? st.backgroundColor : undefined,
              color: bubble ? st.color : undefined,
              radius: bubble || st.borderRadius !== '0px' ? st.borderRadius : undefined,
              font: isText(el) || /^H\d$/.test(el.tagName) ? `${st.fontSize} ${st.fontWeight} ${st.lineHeight}` : undefined,
              pad: st.padding !== '0px' ? st.padding : undefined,
              margin: st.margin !== '0px' ? st.margin : undefined,
              inlineSize: sized ? `${el.style.width}x${el.style.height}` : undefined,
              bubble: bubble || undefined,
            });
          }
          for (const c of el.children) walk(c, depth + 1);
        };
        walk(document.body, 0);
        // Every element of the first chat row (sizes only), to restyle avatars and spacing precisely.
        const rowDetail = [];
        const row = document.querySelector('[role="grid"] [role="row"]');
        const detail = (el, depth) => {
          if (rowDetail.length > 300) return;
          const r = el.getBoundingClientRect(), st = getComputedStyle(el);
          rowDetail.push({d: depth, tag: el.tagName.toLowerCase(), role: el.getAttribute('role') || undefined,
            box: [r.x, r.y, r.width, r.height].map(Math.round), pos: st.position !== 'static' ? st.position : undefined,
            radius: st.borderRadius !== '0px' ? st.borderRadius : undefined,
            bg: st.backgroundColor !== 'rgba(0, 0, 0, 0)' ? st.backgroundColor : undefined,
            font: el.tagName === 'SPAN' ? `${st.fontSize} ${st.fontWeight}` : undefined,
            attrs: ['width', 'height', 'style'].filter(a => el.hasAttribute(a)).map(a => `${a}=${(el.getAttribute(a) || '').slice(0, 60)}`).join(' ') || undefined});
          for (const c of el.children) detail(c, depth + 1);
        };
        if (row) detail(row, 0);
        // Top of the chat pane, a few levels deep.
        const mainLayout = [];
        const mainEl = document.querySelector('[role="main"]');
        const shallow = (el, depth) => {
          if (depth > 9 || mainLayout.length > 250) return;
          const r = el.getBoundingClientRect(), st = getComputedStyle(el);
          if (r.height > 20) mainLayout.push({d: depth, tag: el.tagName.toLowerCase(), role: el.getAttribute('role') || undefined,
            box: [r.x, r.y, r.width, r.height].map(Math.round),
            bg: st.backgroundColor !== 'rgba(0, 0, 0, 0)' ? st.backgroundColor : undefined,
            bgImage: st.backgroundImage !== 'none' ? 'yes' : undefined,
            radius: st.borderRadius !== '0px' ? st.borderRadius : undefined,
            font: /^H\d$/.test(el.tagName) ? `${st.fontSize} ${st.fontWeight}` : undefined});
          for (const c of el.children) shallow(c, depth + 1);
        };
        if (mainEl) shallow(mainEl, 0);
        // Avatar-sized boxes in every loaded chat row (sizes and inline styles only).
        const rows = Array.from(document.querySelectorAll('[role="grid"] [role="row"]')).slice(0, 60).map(row => {
          const link = row.querySelector('a[href]');
          const squares = Array.from(row.querySelectorAll('*')).filter(el => {
            const r = el.getBoundingClientRect();
            return r.width >= 30 && r.width <= 80 && Math.abs(r.width - r.height) < 2;
          }).slice(0, 8).map(el => {
            const r = el.getBoundingClientRect();
            return `${el.tagName.toLowerCase()} ${Math.round(r.width)} ${(el.getAttribute('style') || '').slice(0, 70)} ${['width','height'].filter(a => el.hasAttribute(a)).map(a => a + '=' + el.getAttribute(a)).join(' ')}`;
          });
          return {href: link ? redact(link.getAttribute('href')).replace(/\/t\/[^/]+/, '/t/<thread>') : null, squares};
        });
        return JSON.stringify({
          rows, rowDetail, mainLayout,
          path: redact(location.pathname), htmlClass: document.documentElement.className,
          viewport: [innerWidth, innerHeight], vars, nodes,
        }, null, 1);
      };
    })();
    """#

    // MARK: - Theme

    /// Warm, minimal palette. Works by overriding Facebook's own CSS variables (stable names)
    /// rather than its generated class names (which change constantly).
    /// Chat colours are never touched: bubbles, the chat header and the composer keep each
    /// conversation's own Messenger theme (or Messenger's default), exactly as set up in Messenger.
    static let themeCSS = """
    /* ===== Mesh theme: base palette ===== */
    :root, .__fb-light-mode {
      --mesh-bg: #FAF9F5;
      --mesh-sidebar: #F3F1EB;
      --mesh-surface: #FFFFFF;
      --mesh-raised: #EFEDE6;
      --mesh-text: #1F1E1C;
      --mesh-text-2: #6F6D66;
      --mesh-border: #E5E2D8;
      --mesh-hover: rgba(31, 30, 28, 0.05);
      --mesh-active: rgba(31, 30, 28, 0.08);
    }
    .__fb-dark-mode, :root.__fb-dark-mode {
      --mesh-bg: #262624;
      --mesh-sidebar: #1E1E1C;
      --mesh-surface: #30302E;
      --mesh-raised: #353533;
      --mesh-text: #F4F3EE;
      --mesh-text-2: #A3A098;
      --mesh-border: #363532;
      --mesh-hover: rgba(255, 255, 255, 0.05);
      --mesh-active: rgba(255, 255, 255, 0.08);
    }

    :root, .__fb-light-mode, .__fb-dark-mode {
      /* Fonts */
      --mesh-sans: "Avenir Next", "Avenir", -apple-system, BlinkMacSystemFont, system-ui, sans-serif;
      --mesh-serif: "New York", ui-serif, Georgia, serif;
      --font-family-apple: var(--mesh-sans) !important;
      --font-family-system-fds: var(--mesh-sans) !important;
      --font-family-default: var(--mesh-sans) !important;
      --text-input-field-font-family: var(--mesh-sans) !important;

      /* Surfaces */
      --web-wash: var(--mesh-bg) !important;
      --wash: var(--mesh-bg) !important;
      --surface-background: var(--mesh-bg) !important;
      --nav-bar-background: var(--mesh-bg) !important;
      --messenger-card-background: var(--mesh-bg) !important;
      --card-background: var(--mesh-surface) !important;
      --card-background-flat: var(--mesh-surface) !important;
      --popover-background: var(--mesh-surface) !important;
      --popover-card-background: var(--mesh-surface) !important;
      --comment-background: var(--mesh-raised) !important;
      --input-background: var(--mesh-raised) !important;
      --secondary-button-background: var(--mesh-raised) !important;
      --tooltip-background: var(--mesh-surface) !important;
      --toast-background: var(--mesh-surface) !important;

      /* Text & lines */
      --primary-text: var(--mesh-text) !important;
      --secondary-text: var(--mesh-text-2) !important;
      --placeholder-text: var(--mesh-text-2) !important;
      --primary-icon: var(--mesh-text) !important;
      --secondary-icon: var(--mesh-text-2) !important;
      --divider: var(--mesh-border) !important;
      --media-inner-border: var(--mesh-border) !important;
      --hover-overlay: var(--mesh-hover) !important;
      --press-overlay: var(--mesh-active) !important;

      /* Accent */
      --accent: var(--mesh-accent) !important;
      --blue-link: var(--mesh-accent) !important;
      --filter-accent: var(--mesh-accent) !important;
      --primary-button-background: var(--mesh-accent) !important;
      --primary-button-text: var(--mesh-on-accent) !important;
      --primary-deemphasized-button-background: var(--mesh-accent-soft) !important;
      --primary-deemphasized-button-text: var(--mesh-accent) !important;


      /* Shape: flat, edge-to-edge, gently rounded */
      --messenger-card-spacing: 0px !important;
      --messenger-card-corner-radius: 0px !important;
      --messenger-card-box-shadow: none !important;
      --chat-bubble-border-radius: 14px !important;
      --chat-bubble-padding-vertical: 8px !important;
      --chat-bubble-padding-horizontal: 13px !important;
      --input-corner-radius: 10px !important;
      --chip-corner-radius: 8px !important;
      --button-corner-radius: 8px !important;
      --list-cell-corner-radius: 8px !important;
      --nav-list-cell-corner-radius: 8px !important;
      --card-corner-radius: 12px !important;
      --scroll-thumb: rgba(128, 128, 128, 0.3) !important;
    }

    /* ===== Typography ===== */
    html, body { background: var(--mesh-bg) !important; }
    body, input, textarea, button, span[dir="auto"], [contenteditable="true"] {
      font-family: var(--mesh-sans) !important;
      -webkit-font-smoothing: antialiased;
      letter-spacing: 0.005em;
    }
    h1, h1 *, h2, h2 * {
      font-family: var(--mesh-serif) !important;
      font-weight: 500 !important;
      letter-spacing: -0.01em !important;
    }

    /* ===== Sidebar (chat list) ===== */
    [role="navigation"][aria-label="Thread list"] {
      background: var(--mesh-sidebar) !important;
      border-right: 1px solid var(--mesh-border) !important;
      --surface-background: var(--mesh-sidebar) !important;
      --web-wash: var(--mesh-sidebar) !important;
      --card-background: var(--mesh-sidebar) !important;
      --secondary-button-background: transparent !important;   /* plain icon buttons, no grey circles */
      --input-background: var(--mesh-bg) !important;
    }
    [aria-label="Thread list"] h1, [aria-label="Thread list"] h1 * { font-size: 22px !important; line-height: 28px !important; }
    [aria-label="Thread list"] [role="button"][aria-label], [aria-label="Thread list"] a[aria-label="Start a new message"] {
      border-radius: 8px !important;
    }

    /* Search: a quiet field with a hairline border */
    [aria-label="Thread list"] label:has(input[role="combobox"]) {
      border-radius: 10px !important;
      box-shadow: inset 0 0 0 1px var(--mesh-border) !important;
    }
    [aria-label="Thread list"] input[role="combobox"] { border-radius: 10px !important; font-size: 13.5px !important; }

    /* Filter tabs: small rounded rectangles instead of pills */
    [role="tab"] { border-radius: 8px !important; }
    [role="tab"] span { font-size: 13px !important; font-weight: 500 !important; }
    [role="tab"]:focus-visible { outline: 2px solid var(--mesh-accent-soft) !important; outline-offset: 1px; box-shadow: none !important; }

    /* Chat rows: compact, quieter */
    a[href*="/messages/t/"], a[href*="/messages/e2ee/t/"] { border-radius: 8px !important; }
    a[aria-current="page"][href*="/t/"] { background: var(--mesh-active) !important; }
    [aria-label="Thread list"] [role="row"] a > div[style*="--x-paddingBlock"] {
      --x-paddingBlock: 5px !important;
      --x-paddingInline: 8px !important;
    }
    /* Avatars 56px -> 40px. Facebook builds avatars several ways (inline size, class size, CSS variables),
       but the avatar column is always the first box in the row's content, so scale that as a block. */
    [aria-label="Thread list"] [role="row"] div[style*="--x-paddingBlock"] > div > div:first-child {
      zoom: 0.715;
    }
    /* Name line / spacer / preview line */
    [aria-label="Thread list"] [role="row"] div[style="height: 8px;"] { height: 2px !important; }
    [aria-label="Thread list"] [role="row"] div:has(+ div[style="height: 8px;"]) span[dir="auto"] {
      font-size: 13.5px !important;
      font-weight: 600 !important;
      line-height: 18px !important;
    }
    [aria-label="Thread list"] [role="row"] div[style="height: 8px;"] + div span[dir="auto"],
    [aria-label="Thread list"] [role="row"] div[style="height: 8px;"] + div abbr span {
      font-size: 12.5px !important;
      line-height: 16px !important;
    }
    /* Per-row "More options" button: no grey circle */
    [aria-label="Thread list"] [role="row"] [aria-label="More options"] {
      background: var(--mesh-sidebar) !important;
      box-shadow: 0 0 0 1px var(--mesh-border) !important;
      border-radius: 8px !important;
    }
    [aria-label="Thread list"] [role="row"] [aria-label="More options"] + [role="none"],
    [aria-label="Thread list"] [role="row"] [aria-label="More options"] [role="none"] { border-radius: 8px !important; }

    /* ===== Composer ===== */
    [role="main"] [contenteditable="true"][role="textbox"] { caret-color: var(--mesh-accent); }

    /* ===== Scrollbars ===== */
    ::-webkit-scrollbar { width: 8px; height: 8px; }
    ::-webkit-scrollbar-thumb { background: rgba(128, 128, 128, 0.28); border-radius: 8px; }
    ::-webkit-scrollbar-track { background: transparent; }
    """

    /// The accent colour block, generated from the chosen accent.
    static func accentCSS(_ accent: Accent) -> String {
        """
        :root, .__fb-light-mode {
          --mesh-accent: \(accent.light.css);
          --mesh-accent-soft: \(accent.light.css(alpha: 0.13));
          --mesh-on-accent: \(accent.onLight.css);
        }
        .__fb-dark-mode, :root.__fb-dark-mode {
          --mesh-accent: \(accent.dark.css);
          --mesh-accent-soft: \(accent.dark.css(alpha: 0.16));
          --mesh-on-accent: \(accent.onDark.css);
        }
        """
    }

    // MARK: - Facebook removal

    /// Hides everything that isn't messaging.
    static let messagesOnlyCSS = """
    /* ===== Mesh: Messages only ===== */
    [role="banner"] { display: none !important; }                       /* Facebook top bar */
    :root, .__fb-light-mode, .__fb-dark-mode { --header-height: 0px !important; }  /* ...and the space it reserved */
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

      The theme colours and fonts are CSS variables you can override, e.g.:
      :root, .__fb-light-mode, .__fb-dark-mode { --mesh-sans: "Helvetica Neue", sans-serif; }
      .__fb-dark-mode { --mesh-bg: #1A1A1A; }
    */

    """
}
