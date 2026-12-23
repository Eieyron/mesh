# Mesh

A tiny, native macOS app for Messenger. It does what Electron wrappers do, but at a fraction of the size and memory.

Mesh is about 1 MB of Swift. It shows Facebook's Messages page in WebKit, the engine Safari uses, which comes with macOS. It does not ship a copy of Chromium. Everything else on Facebook is stripped away, and the page gets a calm, warm theme.

> **Not affiliated with, endorsed by, or connected to Meta Platforms, Inc.**
> "Messenger" and "Facebook" are trademarks of Meta. Mesh loads the official facebook.com/messages website. It does not use any private API.

> **Why facebook.com?** Meta retired messenger.com in April 2026, and the web version of Messenger now lives at `facebook.com/messages`. You need a Facebook account to use it on the web.

## Features

**Clean and calm**
- Messages only: Facebook's top bar, feed, Marketplace, Stories and other sections are hidden. Facebook links that aren't chats open in your browser.
- A warm, minimal redesign: Avenir Next for the interface, New York serif headings, a flat edge-to-edge layout, compact chat list, softer bubbles. It follows Light or Dark mode, and you can turn it off under **View → Mesh Theme**.
- Six accent colors under **View → Accent Color**: Mist Blue (default), Terracotta, Monochrome, Plum, Sage and Honey. The Dock icon follows the accent.
- Every conversation keeps its own Messenger theme: bubble colors, gradients and backgrounds look the same as on your phone.
- A slim sidebar on the left, like Caprine's: **Chats**, **Marketplace** conversations, **Message Requests** and **Archived Chats** (**⌥⌘1–4**), plus your account menu and a chat-list toggle. Hide it with **View → Show Sidebar** (**⇧⌘L**).
- **Mark All as Read** (**⇧⌘R**, or the ✓ button at the top right of the window).
- A slim native title bar showing the open chat's name.

**Core**
- Native macOS notifications. Click one to open the chat, or reply from the notification.
- Unread count on the Dock icon and in the menu bar.
- Closing the window hides it, so messages keep arriving.
- External links open in your default browser, with Facebook's `l.php` link tracking and `fbclid` removed.
- Downloads go straight to `~/Downloads`.
- File and photo uploads, plus voice and video calls (call windows open separately).
- Remembers zoom and window position. Reconnects by itself after you go offline or the Mac wakes from sleep.

**Comfort**
- Menu bar icon with an unread count. The Dock icon can be hidden.
- Global shortcut **⌥⌘M** to show or hide Mesh from anywhere.
- **⌘1–⌘9** jump to a conversation, and **⌃Tab** / **⌃⇧Tab** move to the next or previous one.
- Appearance: System, Light or Dark.
- Hide the chat list for a compact view (**⌘⇧S**).
- Open at Login, Start Hidden, Always on Top.
- Custom CSS. Use **View → Edit Custom CSS…** and changes apply when you switch back.
- Spell checking, using the languages set in macOS.
- Multiple accounts, each in its own window with separate sign-in data.

**Privacy**
- Private Mode (**⌘⇧P**) blurs names and messages until you hover over them.
- Notification previews: show sender and message, sender only, or nothing.
- Mute notifications. macOS Focus and Do Not Disturb are respected automatically.
- Optional blocking of Facebook telemetry and pixel endpoints.

**Low resource use**
- Throttles the page while the window is hidden.
- Optional auto-reload while hidden (every 6, 12 or 24 h) to free memory Messenger leaks over time.
- Live memory readout in the **Mesh** menu.

## Install

### Download
Get `Mesh.zip` from [Releases](../../releases), unzip it, and move **Mesh.app** to Applications.

Mesh isn't notarized by Apple, because that requires a paid developer account. The first time, **right-click Mesh.app → Open → Open**. You can also allow it in **System Settings → Privacy & Security**.

### Build it yourself
You need macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/Eieyron/mesh.git
cd mesh
./build.sh --install     # builds a universal app and copies it to /Applications
```

`./build.sh --native` builds only for your Mac's CPU, which is faster. The app is written to `build/Mesh.app`.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌥⌘M | Show or hide Mesh (global) |
| ⌘1 … ⌘9 | Jump to conversation 1–9 |
| ⌃Tab / ⌃⇧Tab | Next or previous conversation |
| ⇧⌘R | Mark all as read |
| ⌘⇧S | Hide chat list |
| ⌘⇧P | Private mode |
| ⌘⇧T | Always on top |
| ⌘⇧M | Mute notifications |
| ⌘⇧N | Add account |
| ⌘R | Reload |
| ⌘= / ⌘- / ⌘0 | Zoom in / out / actual size |
| ⌘W | Hide window |

## How it works

| File | What it does |
|---|---|
| `Sources/AppDelegate.swift` | Menus, menu bar icon, settings, notifications, accounts |
| `Sources/Account.swift` | One window and web view per account: navigation, downloads, calls, uploads |
| `Sources/Scripts.swift` | JavaScript and CSS injected into the page: theme, Messages-only rules, notification bridge, shortcuts |
| `Sources/Theme.swift` | Native palette and the slim title bar |
| `Sources/Support.swift` | Global hotkey, telemetry blocklist, memory readout, URL helpers |
| `Sources/Settings.swift` | Preferences, stored in `UserDefaults` |
| `scripts/make-icon.swift` | Draws the app icon |

Facebook changes its page often. The theme overrides Facebook's own CSS variables. Layout-dependent features (hiding the chat list, private-mode blur, conversation shortcuts, notification reply) use ARIA roles and link patterns rather than generated class names. They can still break. If one does, run **Help → Export Page Structure…**. It saves the page's layout and color variables (no message text) to a file you can attach to an issue after checking it.

## Limitations
- **Blocking "seen" and typing indicators isn't possible.** Messenger now sends these over its live connection, not as separate requests that could be blocked.
- **Notification reply checks the chat before sending.** If Mesh can't confirm the right chat opened, it types your reply but doesn't send it, and opens the window so you can check.
- **The unread count comes from the page title.** Facebook may include its other notifications in that number.
- **The memory readout counts the app plus its page processes.** It doesn't include WebKit's shared networking or GPU processes.

## License
[MIT](LICENSE)
