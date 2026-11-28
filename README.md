# Orca Touch Bar

**[Orca](https://github.com/stablyai/orca) on the MacBook Pro Touch Bar.** One tap for what takes a shortcut or
two or three clicks in Orca, on a bar that follows what you have on screen.

![A MacBook Pro keyboard with Orca on its Touch Bar, and the MacBook Pro models it works on](media/cover.jpg)

- **One tap** for a new worktree, a new agent or a new terminal, for search and for dictation.
- **It follows the tab on screen**: an agent, a terminal, a diff and a browser tab each get their own buttons.
- **It tells you which agents need you**, and a permission prompt can be answered from the bar.

The bar appears by itself when Orca is the active app and gives the strip back when you switch away.

**To install it**, [open it in Orca](https://orca.dev/plugins/ricardogranar.touch-bar?catalog=community) or run
`orca plugin install ricardogranar/orca-touch-bar`. It works on every MacBook Pro with a Touch Bar that runs
Orca: see [Compatibility](#compatibility), and [Install](#install) for the details.

## Twenty seconds of it

A new worktree, a terminal and an agent with one tap each, a dictated prompt, the buttons changing with the tab
on screen, and a Yes to an agent that asks.

![Twenty seconds of the bar in use](https://raw.githubusercontent.com/ricardogranar/orca-touch-bar/assets/promo.gif)

## The contextual layout (default)

Icons only, so the bar is the same size in every language, and each one does in a tap what takes a shortcut or
two or three clicks in Orca. The first three never move:

- **Branch ＋**: a new worktree (Orca's *Create worktree*).
- **Sparkles ＋**: a new agent in the worktree on screen, with Orca's default agent.
- **Terminal ＋**: a new terminal in the worktree on screen.

After them come the buttons for the tab that is active in Orca:

| You are in | Buttons |
|---|---|
| An agent, a terminal, anything else | Search · Changes |
| A file or diff | previous change · next change · Changes |
| A browser tab | back · forward · reload |

- **Search** (magnifying glass) opens Orca's *Search everything*. It presses Orca's own menu item, so it works
  whatever shortcut your Orca profile has for it (⌘K on a new profile, ⌘J on an older one) and wherever the
  keyboard focus is.
- **Changes** (±) shows the worktree's changed files in Orca's sidebar. It does not open them: the built-in
  `changes.open` button opens every changed file as a diff tab instead.

And on the right, always:

- **Trash can**: deletes the worktree on screen, after asking. The bar says which worktree goes and how many
  files with uncommitted changes go with it, and waits for **Delete** or **✕**; twelve seconds without an answer
  is a no. The branch is kept. It is not there on a repository's main checkout, which cannot be deleted.
- **Status**: one glyph and a number for your agents. Amber ● is how many need you, blue ◐ how many are
  working, green ✓ how many finished today. Tap it for the list.
- **Microphone**: starts Orca's voice dictation.
- **‹** (far right): makes room for the Control Strip, see [Width](#width).

![In an agent's chat](docs/screenshots/agent.png)

At full width there is room for two lines about what is on screen: the agent in front, its state and what it is
doing, or the file or page.

| A diff | A browser tab |
|---|---|
| ![Changes](docs/screenshots/changes.png) | ![Browser](docs/screenshots/browser.png) |

**While you dictate** the middle becomes one big stop button with a timer; **✕** discards the dictation and the
**paper plane** finishes it and sends the message. The bar also stays lit: macOS dims the Touch Bar after a
minute without typing and switches it off at 75 s, which is what talking instead of typing looks like to it.

![Dictating](docs/screenshots/dictating.png)

**The trash can asks first**, and deletes through Orca's CLI. Orca's own shortcut for it (⇧⌘⌫) only works while
the keyboard focus is in Orca's sidebar.

![Delete the worktree?](docs/screenshots/delete.png)

**The agent list** (tap the status): one pill per agent, most urgent first, with what it is doing. Tap a pill to
jump to that agent in Orca; ✕ goes back.

![Agents](docs/screenshots/agents.png)

**When an agent needs you** the bar becomes the question, in either layout:

![Needs you](docs/screenshots/needs-you.png)

- **Yes / No** send Enter / Esc to the agent's terminal (`orca terminal send`), which accepts or declines a
  permission prompt in Claude Code and Codex. The eye jumps to it instead.
- Orca chats and open questions cannot be answered from the CLI, so they get **Answer in Orca**.
- With several waiting, **+N ›** steps through them. **✕** puts the question off: the agent stays amber.

## The classic layout

Agents on the left, the same buttons everywhere on the right (new worktree, agent, terminal and search). Pick it in the menu bar icon → *Classic layout*.

![Classic](docs/screenshots/classic.png)

## Width

The bar starts on the whole strip (1004 pt). **‹** shrinks it to sit beside the Control Strip (volume,
brightness, Siri), the way Mail or Chrome do, and **↔** takes the whole strip back. The bar is there in both; the
choice is remembered.

![Beside the Control Strip](docs/screenshots/shared.png)

There the two lines about what is on screen go, and a button of yours that has a title shows it without its icon.

Beside the Control Strip, macOS adds its own **✕** on the left, which closes the bar. To bring it back, tap the
Orca icon in the Control Strip, or leave Orca and come back. That icon is there in every app, with a dot when an
agent needs you (amber) or is working (blue), and opens the bar from anywhere.

![Control Strip](docs/screenshots/control-strip.png)

## Your own buttons

`~/.config/orca-touch-bar/config.json` says which buttons each context shows and defines new ones. Menu bar icon
→ *Edit buttons* creates it from the defaults and opens it; it is reloaded when you save it. Without the file
the built-in defaults apply.

```json
{
  "contexts": {
    "agent":    ["worktree.new", "agent.new", "terminal.new", "search", "sourceControl"],
    "terminal": ["worktree.new", "agent.new", "terminal.new", "dev", "git.status", "search"],
    "file":     ["worktree.new", "agent.new", "terminal.new", "change.prev", "change.next", "sourceControl"],
    "browser":  ["worktree.new", "agent.new", "terminal.new", "browser.back", "browser.forward", "browser.reload"],
    "other":    ["worktree.new", "agent.new", "terminal.new", "search", "sourceControl"]
  },
  "classic": ["worktree.new", "agent.new", "terminal.new", "search"],
  "buttons": [
    { "id": "git.status", "title": "git status", "type": "git status", "enter": true },
    { "id": "dev",        "title": "pnpm dev",   "type": "pnpm dev" },
    { "id": "files",      "symbol": "doc.text.magnifyingglass", "keys": "cmd+p" },
    { "id": "sim",        "symbol": "iphone", "badge": "plus", "shell": "open -a Simulator" },
    { "id": "claude",     "title": "Claude",     "orca": ["agent", "launch", "--agent", "claude", "--worktree", "{worktree}", "--focus"] }
  ]
}
```

A button has an `id`, a `title`, optionally a `symbol` (an [SF Symbol](https://developer.apple.com/sf-symbols/)
name) and one of the keys below. With a `symbol` and no `title`, or with `"iconOnly": true`, it is shown as its
icon alone. `"badge"` puts a small second symbol on the icon's corner: `"plus"` is how the built-in buttons say
"new".

| Key | Does |
|---|---|
| `"type": "text"` | Sends the text to the terminal on screen (`"enter": false` to not run it). Outside a terminal it is typed. |
| `"keys": "cmd+shift+j"` | Types a shortcut. Modifiers: `cmd` `shift` `alt` `ctrl`; keys: letters, digits, `return` `escape` `tab` `space` `f1`…`f12`, arrows, punctuation. |
| `"orca": [...]` | Runs an `orca` CLI command. `{worktree}` is the worktree on screen, `{agent}` Orca's default agent. |
| `"shell": "..."` | Runs a shell command in the folder of the worktree on screen. |
| `"menu": ["id", ...]` | Opens a second row with those buttons. |

Built-in ids: `new` (a ＋ that opens a second row with everything that can be created) `worktree.new` `worktree.delete` `worktree.prev` `worktree.next` `agent.new` `agent.stop` `send`
`chat.toggle` `dictate` `terminal.new` `terminal.clear` `terminal.split` `terminal.splitDown` `sourceControl` `changes.open`
`change.prev` `change.next` `review.note` `file.save` `file.go` `search` `browser.new` `browser.back`
`browser.forward` `browser.reload` `browser.address` `tab.prev` `tab.next` `tab.close` `sidebar`.
The ones that type a shortcut use Orca's default keys; if you changed one in Orca, define a button with the same
id and your keys (`search` needs none: it uses Orca's menu). The bar shows up to eight context buttons at full
width and six beside the Control Strip.

## Settings

In the menu bar icon: the layout, *Edit buttons*, and

- **Show when Orca becomes active** (on): show the bar whenever Orca becomes the active app.
- **Full width** (on): same as ‹ / ↔ on the bar.
- **Alert in other apps when an agent needs you** (off): take the Touch Bar in any app while an agent waits.
- **Orca icon in the Control Strip** (on): macOS has one slot for this, so it replaces the Now Playing button.
- **Keep it running (and open at login)** (on): the installed copy runs as a launchd agent of your user, so it
  starts with the Mac and is started again if anything stops it, and the bar is already there whenever you open
  Orca. While Orca is closed it does nothing. *Quit* in this menu stops it until the next login, or until you
  open the app again.
- **Accessibility permission**: buttons that type a shortcut or press an Orca menu item (dictation, search, new
  worktree, Changes…) need it, because Orca has no CLI command for them. The first tap asks. Buttons that go through the `orca` CLI need nothing.

## Install

### From Orca

[Open in Orca](https://orca.dev/plugins/ricardogranar.touch-bar?catalog=community), or in a terminal:

```sh
orca plugin install ricardogranar/orca-touch-bar
```

Orca's plugin directory takes no binaries, so the plugin carries the Swift source and compiles the app on your
Mac: the first time, and after an update that changes it. It takes under a minute and needs Xcode or the Command
Line Tools (`xcode-select --install`). Orca's status bar says *Touch Bar: building…* meanwhile, and what went
wrong if it could not.

- The bar is on while the plugin is enabled. Disable the plugin and the app quits; remove it and the app also
  stops starting at login. `~/Applications/Orca Touch Bar.app` and `~/.config/orca-touch-bar` are left for you to
  delete.
- Orca's command palette has *Touch Bar: Status*, *Touch Bar: Rebuild and restart* and *Touch Bar: Create a
  signing identity*. Without that identity the app is signed ad hoc, and macOS asks for the Accessibility
  permission again after every update that rebuilds the app.

### By hand

Run `./make-signing-cert.sh` once: it creates a self-signed identity in your login keychain and `build.sh` signs
with it, so macOS keeps the Accessibility permission across rebuilds (an ad-hoc signature changes every build, and
macOS then silently stops trusting the app while still listing it as allowed).

`./build.sh --install` → `~/Applications/Orca Touch Bar.app`, and starts it (it restarts a running copy).
It needs Xcode or the Command Line Tools (`xcode-select --install`) and nothing else.

Either way the app has no Dock icon; its settings and *Quit* are in its menu bar icon. The first start adds
`~/Library/LaunchAgents/local.orca-touch-bar.agent.plist`, which macOS announces as a new background item.
Dictation needs Voice turned on in Orca's settings and its default shortcut ⌘E.

## Compatibility

Every MacBook Pro with a Touch Bar that can run Orca. Orca itself needs macOS 13.4.

| MacBook Pro | Its newest macOS | What has been checked |
|---|---|---|
| 13-inch M2 (2022) | 27 Golden Gate | Everything, on the Mac itself, on macOS 26.6.2 and 27.2.1. |
| 13-inch M1 (2020) | 27 Golden Gate | The same build as the M2. Not tried on one. |
| Intel: 16-inch 2019, 13-inch 2020 with four ports | 26 Tahoe | Built and started on an Intel machine with macOS 26, on every push. |
| Intel: the other 2018 to 2020 models | 15 Sequoia | Built and started on an Intel machine with macOS 15, on every push. |
| Intel: 2017 | 13 Ventura | Compiles with the newest compiler that macOS has (Swift 5.9, Xcode 15.2). Not run on that macOS. |
| Intel: 2016 | 12 Monterey | No: Orca does not run there. |

- The Intel build has drawn the bar and taken taps on a real Touch Bar, the M2's, through Rosetta. It has not been
  on an Intel Mac's own Touch Bar. The calls the bar depends on (see [How it works](#how-it-works)) are the ones
  MTMR has made on Intel Macs since macOS 10.14.
- `dev/probe.swift` says whether a Mac has those calls, without showing anything. If your Mac is not the one in
  the first row, an issue with what it prints, and whether the bar works, is welcome.
- The app builds for macOS 11 and with compilers back to Swift 5.5 (Xcode 13.2), so it is Orca that sets the
  oldest macOS.
- **Orca**: tested with 1.4.280.
- **Upgrading macOS** needs nothing: after the upgrade from 26 to 27 launchd started the installed app at login
  and the Accessibility permission was still there.
- The Touch Bar calls are private, so a future macOS can remove them. The app checks for them when it starts and
  logs it to `~/Library/Logs/OrcaTouchBar.log` if they are gone.

## How it works

- Orca is an Electron app and its plugins cannot set a Touch Bar, so this is a separate background app that
  presents a *system-modal* Touch Bar over Orca's (`Sources/SystemBar.swift`). Those are private AppKit calls, the
  ones MTMR, Pock and BetterTouchTool use; they are looked up at run time, so a macOS without them shows nothing
  rather than crashing.
- The Orca plugin (`orca-plugin.json`, `plugin/worker.mjs`) is only the installer: its worker runs `build.sh`
  when the app is missing or older than the plugin, and writes its process id to
  `~/.config/orca-touch-bar/plugin.json`. The app reads that file (`Sources/Plugin.swift`): with it, the app runs
  only while that worker does. Without it, the app was installed by hand and runs on its own.
- The copy that runs is always the one launchd started (`Sources/Launchd.swift`): a copy opened from Finder,
  `open` or a terminal sets the agent up and quits. That is what keeps it alive, and it gives the app launchd's
  environment instead of the launcher's. `open` passes its caller's environment on, and Orca stops every process
  that carries an agent session's `ORCA_PROVIDER_TREE` when that session closes, so a copy started from an agent's
  shell used to vanish with the session, with nothing to start it again.
- Agent status (`worktree.ps`) and the active tab (`session.tabs.list`) are read once a second over the local
  socket the `orca` CLI itself uses (~10 ms a read). That socket is Orca's internal protocol: if a read fails the
  app falls back to `orca worktree ps --json` every 3 s, and the contextual layout stays on its general buttons.
- Everything that changes something goes through the `orca` CLI, or through a keystroke where Orca has no
  command. Search presses Orca's own menu item through the Accessibility API (`Sources/OrcaMenu.swift`) instead
  of typing its shortcut, which differs between Orca profiles.
- The bar is one view as wide as the strip (`Sources/BarView.swift`); every control is a real `NSButton`. Layouts
  are rebuilt only when their structure changes, never under a finger.
- "Dictating" is read from CoreAudio (is the default microphone in use), since Orca does not report it.

## Dev

- Run the binary with mock data, on top of any app, for a few seconds (quit the installed copy first: a second
  one exits):
  `OTB_MOCK=home OTB_FORCE=1 OTB_EXIT_AFTER=5 "build/Orca Touch Bar.app/Contents/MacOS/OrcaTouchBar"`
  - `OTB_MOCK`: `home`, `waiting`, `chat`, `many`, `empty`, `offline`.
  - `OTB_FOCUS`: `terminal`, `file`, `browser`, `other` (default: an agent). `OTB_LAYOUT=classic`,
    `OTB_AGENTS=1`, `OTB_MENU=1` (the second row of `new`), `OTB_LANG=es|en`, `OTB_MAIN=1` (a main checkout: no trash can), `OTB_CONFIRM=3` (the question before deleting a worktree, with that many changed files), `OTB_REC=1` (dictating), `OTB_WIDE=1|0` (full width or beside
    the Control Strip, without touching the setting), `OTB_HIDE=1` (start hidden: Control Strip icon only).
- `screencapture -b shot.png` takes a picture of the Touch Bar.
- `dev/probe.swift` checks a Mac for the private calls the bar needs: `swiftc -O -o build/probe dev/probe.swift && build/probe`.
- `dev/tap.swift` taps the Touch Bar at an x position, with a real touch event:
  `swiftc -O -o build/tap dev/tap.swift && build/tap 26`.
- With `OTB_DEBUG=1` the app logs each button it runs and its state twice a second, and takes stand-ins for
  touches as a distributed notification named `local.orca-touch-bar.debug` whose object is `width`, `agents`,
  `new`, `tray` or `hide`.
- Errors from `orca` are logged to `~/Library/Logs/OrcaTouchBar.log`.
- Quit it with its menu, or `osascript -e 'tell application id "local.orca-touch-bar" to quit'`: launchd leaves
  it stopped after a clean quit, and `open ~/Applications/Orca\ Touch\ Bar.app` starts it again. Do that after
  a mock run, or the bar stays gone. After `kill` launchd starts it again within a second or two. Never
  `kill -9`: a bar that is not taken down leaves the Control Strip black until the next bar is shown.
- `launchctl print gui/$(id -u)/local.orca-touch-bar.agent` says whether launchd is running it, how many times
  it has started it and the last exit code.

## License

[MIT](LICENSE). An independent project: it is not made or endorsed by the authors of Orca.

Its companion is [Orca Deck](https://github.com/ricardogranar/orca-deck).
