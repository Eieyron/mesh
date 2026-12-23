# Mesh

A tiny, native macOS app for Messenger. It does what Electron wrappers do, but at a fraction of the size and memory.

Mesh is about 1 MB of Swift. It shows messenger.com in WebKit, the engine Safari uses, which comes with macOS. It does not ship a copy of Chromium.

> **Not affiliated with, endorsed by, or connected to Meta Platforms, Inc.**
> "Messenger" and "Facebook" are trademarks of Meta. Mesh loads the official messenger.com website. It does not use any private API.

## Features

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
- Hide the sidebar for a compact chat view (**⌘⇧S**).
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
| ⌘⇧S | Hide sidebar |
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
| `Sources/Scripts.swift` | JavaScript and CSS injected into messenger.com (notification bridge, shortcuts, styles) |
| `Sources/Support.swift` | Global hotkey, telemetry blocklist, memory readout, URL helpers |
| `Sources/Settings.swift` | Preferences, stored in `UserDefaults` |
| `scripts/make-icon.swift` | Draws the app icon |

Messenger changes its page often. Features that depend on its layout (sidebar hiding, private-mode blur, conversation shortcuts, notification reply) use stable ARIA roles rather than generated class names, but they can still break. If one breaks, please open an issue.

## Limitations
- **Blocking "seen" and typing indicators isn't possible.** Messenger now sends these over its live connection, not as separate requests that could be blocked.
- **Notification reply checks the chat before sending.** If Mesh can't confirm the right chat opened, it types your reply but doesn't send it, and opens the window so you can check.
- **The memory readout counts the app plus its page processes.** It doesn't include WebKit's shared networking or GPU processes.

## License
[MIT](LICENSE)
