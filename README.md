<p align="center"><img src="docs/icon.png" width="128" alt="ReTerm icon"></p>

<h1 align="center">ReTerm</h1>

**"Reopen closed tab", for Terminal windows and Claude Code sessions.**

[![Release](https://img.shields.io/github/v/release/wangmengjames/ReTerm)](https://github.com/wangmengjames/ReTerm/releases/latest)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

English | [简体中文](README.zh-CN.md)

ReTerm is a tiny macOS menu bar app. One click closes every Terminal window and remembers them. Later, pick any one from ReTerm's panel and it comes back in the right folder, with its [Claude Code](https://claude.com/claude-code) session resumed.

Click the menu bar icon to see running sessions in Terminal, iTerm2, VS Code and the Claude app, along with any AI usage limits you choose to track. By default, only the icon appears in the menu bar.

<p align="center"><img src="docs/panel.png" width="400" alt="The ReTerm panel: running Claude Code sessions with their status and a Done button, then sessions finished today with an Open button"></p>

## Why

If you run several Claude Code sessions at once, you end up with a wall of Terminal windows you are afraid to close, because getting one back means finding the folder, running `claude --resume` and picking the right session from a list. ReTerm turns that into one click.

## Features

- **Live sessions**: every running Claude Code session with what it is doing (*Permission request*, *Your turn*, *Working*), where it runs and for how long. Click one to bring its window to the front: the exact Terminal or iTerm2 tab, the VS Code window holding its folder, or the session in the Claude app.
- **Mark one finished**: click **Done** on a Terminal session. It is saved under **Finished today** and its window closes; reopen it from there whenever you like, with the conversation resumed. A session that is still working asks first.
- **Closing the window does not lose the session**: a Claude Code session running in Terminal.app that ends without ReTerm being told (you closed its window, typed `/exit` or `/clear`, quit Terminal, or restarted the Mac) is saved under **Closed today** automatically, ready to reopen with the conversation resumed. Turn it off in ⚙︎ settings with **Remember Sessions I Close Myself**.
- **Customise the menu bar** to show remaining AI quotas, the number of Claude Code sessions waiting for permission or a reply, or both.
- **Hide Session Titles** (in ⚙︎ settings): shows folder names instead of session titles, for screen sharing.
- **English or Chinese**: follows the system language, or pick one in ⚙︎ settings.
- **Save & Close All Terminal Windows**: records every open Terminal tab, then closes them. Warns you first if a Claude session is still working.
- **Close All, Update Claude Code & Reopen**: saves and closes every Terminal tab, runs `claude update`, then opens the same tabs again, so each Claude session resumes on the new version. If the update fails, the tabs still come back and ReTerm shows what `claude update` said.
- **Entries you can recognise**: each one shows the session's title (the same one Claude Code puts in the window title bar) and its folder.
- **Reopen one or all**: Claude Code sessions are resumed with `claude --resume`; plain shells reopen in their folder. Reopened entries get a tick.
- **History**: everything from today is shown open; earlier days (the last 30 groups) are kept under **Earlier**.
- **Save Snapshot Only**: record without closing anything.
- **Windows come back where they were**: each reopened window returns to the position and size it had when it was saved.
- **Reopen the last one from the keyboard**: `⌃⌥⌘T` anywhere brings back the most recently closed tab, like `⌘⇧T` in a browser.
- **Search & Manage** (the magnifying glass): one searchable list of everything ReTerm remembers. Reopen, pin or delete entries; pinned ones stay at the top of the panel and never age out.
- **Codex CLI sessions too**: a Terminal tab running OpenAI Codex is saved with its session and reopened with `codex resume`.
- **Built-in updates**: **Check for Updates…** installs the newest release and relaunches.
- Small and native: a few thousand lines of Swift, no dependencies, universal binary (Apple silicon and Intel).

## AI usage

Click ReTerm and open **⚙︎ → AI Usage**.

- **Show in Panel** selects which services ReTerm monitors. Disconnected services appear only in settings. The panel shows each limit and its local reset time, when available. Refresh manually or wait for the five-minute check.
- **Menu Bar** defaults to **Icon Only**. Select one or more available services to show each one's **lowest remaining percentage**. Percentages follow panel order, skipping services without a reading. The optional waiting count appears first when nonzero. Plan labels stay in the panel.
- **Plan Labels** lets you override the automatic plan name in the panel. Selecting **Automatic** restores the name supplied by the service.

| Service | What ReTerm measures |
| --- | --- |
| ChatGPT · Codex | Sign in to Codex first. **ChatGPT Pro** is a display label. Percentages cover Codex only, via the local app server's read-only `account/rateLimits/read`. |
| Claude Desktop | ReTerm reads the latest Claude Desktop sample. If percentages are unavailable, as can happen on Free, the panel shows only today's approximate foreground time in Claude Desktop on this Mac. Tracking samples every ten seconds, skips idle periods over two minutes and excludes the browser and CLI. |
| Gemini · Web | [Gemini web usage](https://gemini.google.com/usage), via the optional Chrome extension below. The Web timestamp is the actual sample time. |
| Gemini · Antigravity | Gemini models in Antigravity via `agy usage --json`. This allowance is separate from the Gemini web app. |
| Cursor | Click **Connect Cursor**, sign in on Cursor's own page in the ReTerm window, then choose **Check usage**. If available, the dashboard's Auto and API percentages appear separately. The personal usage endpoint is undocumented and can change. Use **Disconnect Cursor** to clear ReTerm's WebKit data. |

**Gemini web** is optional. Choose **AI Usage → Connect Gemini Web… → Set Up & Show Folder** to register the local messaging host and reveal **GeminiBridge**. In Chrome, open Extensions, turn on Developer mode and choose **Load unpacked** with that folder. With Gemini signed in and its usage page in English, click **ReTerm – Gemini web usage** to start. Click again to stop. While enabled it checks the usage page in a temporary background tab every five minutes. It leaves tabs you interact with alone. A **!** means checks paused. Check the page or sign-in and click again to retry. The refresh button in ReTerm rereads the last web sample. Readings expire at reset or after 15 minutes.

## Install

Paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/wangmengjames/ReTerm/main/install.sh | zsh
```

It downloads the latest release into `~/Applications` and starts it. Look for the new icon in the menu bar.

<details>
<summary>Other ways to install</summary>

**Download manually.** Get `ReTerm.zip` from the [latest release](https://github.com/wangmengjames/ReTerm/releases/latest), unzip it and move `ReTerm.app` to your Applications folder. The app is not notarised by Apple, so the first launch is blocked: open System Settings › Privacy & Security and click **Open Anyway**. The install command above avoids this step.

**Build from source.** Needs the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/wangmengjames/ReTerm.git
cd ReTerm
./build.sh install
open ~/Applications/ReTerm.app
```

</details>

The first time you use **Save & Close**, macOS asks whether ReTerm may control Terminal. Allow it. It is only used to find, switch to, close and reposition Terminal windows.

## How it works

- Running sessions are read from `~/.claude/sessions/<pid>.json` (only the session's id, folder, name, status and where it was started from; ReTerm never reads the tokens stored beside them). A file counts only while its process is still the one that wrote it, checked by process start time. The window a session lives in is found by walking up its parent processes to the app.
- Open tabs are found from the process table: every `login` process started by Terminal.app is one tab.
- If a Claude Code process is running in a tab, its folder and session id are read from `~/.claude/sessions/<pid>.json`, and its title from the session transcript. Otherwise the folder of the innermost process in the tab is used.
- Closing sends `SIGHUP` to the processes in each tab (the same signal Terminal sends when you close a window), then asks Terminal to close the now-idle windows.
- Reopening writes a small `.command` script and opens it with Terminal. Claude is started through your interactive login shell, so your own aliases and `PATH` apply.

## Privacy

History stays in `~/Library/Application Support/ReTerm/history.json`. ReTerm checks for GitHub releases at most once a day automatically. Usage checks are opt-in per service. Codex and Antigravity query their own services through local tools without sending a model prompt. Cursor uses a separate WebKit sign-in. No browser cookies or keys are copied from other apps. Claude's daily foreground total is local. The optional extension runs on the exact Gemini usage page and sends only usage percentages, window labels and reset text to ReTerm. Its latest numeric snapshot stays in `~/Library/Application Support/ReTerm/gemini-web.json`. No usage data goes to GitHub.

## Limits

- Save & Close and Reopen work with Terminal.app only (not iTerm2, Ghostty or the VS Code terminal). The live session list covers Terminal, iTerm2, VS Code and its relatives (Cursor, Windsurf, VSCodium) and the Claude app; a session inside tmux is listed but cannot be jumped to. Marking a session finished works for Terminal sessions; if its tab shares a window with other tabs, the session ends but the tab stays open.
- Automatic recording of sessions you close yourself covers Terminal.app only (not iTerm2, VS Code, the Claude app or tmux). A session in which nothing was ever sent is not recorded. A day's **Closed** group holds at most 40 sessions.
- Scrollback and running commands are not restored. A plain shell comes back as a new shell in the same folder.
- The format of `~/.claude/sessions` and of session transcripts is not a documented interface and may change between Claude Code versions.
- After an update, macOS may ask again for permission to control Terminal, because the app is not signed with a developer certificate.

## Command line

```sh
~/Applications/ReTerm.app/Contents/MacOS/ReTerm --usage         # enabled providers, without account identifiers
~/Applications/ReTerm.app/Contents/MacOS/ReTerm --live          # running Claude Code sessions, as the panel lists them
~/Applications/ReTerm.app/Contents/MacOS/ReTerm --jump <id>     # bring that session's window to the front
~/Applications/ReTerm.app/Contents/MacOS/ReTerm --finish <id>   # save that Terminal session under Finished and close it
~/Applications/ReTerm.app/Contents/MacOS/ReTerm --update-claude # run `claude update` only, closing nothing
~/Applications/ReTerm.app/Contents/MacOS/ReTerm --list          # tabs that would be saved now
~/Applications/ReTerm.app/Contents/MacOS/ReTerm --history       # saved snapshots
~/Applications/ReTerm.app/Contents/MacOS/ReTerm --check-update  # current and latest version
```

## Uninstall

If connected, disconnect Cursor and remove the optional Gemini extension and its host manifest `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/io.github.reterm.gemini.json`. Quit ReTerm from its panel, then delete `~/Applications/ReTerm.app` and `~/Library/Application Support/ReTerm`.

## License

MIT
