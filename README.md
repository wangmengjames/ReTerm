<p align="center"><img src="docs/icon.png" width="88" alt="ReTerm"></p>

<h1 align="center">ReTerm</h1>

<p align="center"><strong>Reopen a closed Terminal tab and pick up the conversation.</strong></p>

<p align="center">
  <a href="https://github.com/wangmengjames/ReTerm/releases/latest">Download for Mac</a> ·
  <a href="https://github.com/wangmengjames/ReTerm/releases/download/v0.7.0/ReTerm-demo-zh.mp4">Watch the demo in Chinese</a> ·
  <a href="README.zh-CN.md">简体中文</a>
</p>

ReTerm lives in the macOS menu bar. Save a group of Terminal tabs before switching projects. Return to a Claude Code, Codex CLI or Antigravity CLI tab in its original folder. For a regular shell, ReTerm opens a fresh shell in that folder.

See which Claude Code sessions need your attention and, if you like, check your remaining AI quota. The menu bar shows just the ReTerm icon by default.

<p align="center"><img src="docs/panel.png" width="400" alt="ReTerm with sample sessions, a saved conversation and remaining AI quotas"></p>

## Get started

**macOS 13 or later · Apple silicon and Intel · [MIT](LICENSE)**

1. Download **ReTerm.zip** from the [latest release](https://github.com/wangmengjames/ReTerm/releases/latest). Unzip it, move **ReTerm.app** to Applications, then open it. The app uses an ad hoc signature and has no Apple notarisation. If macOS blocks launch, review the source before choosing **Open Anyway** in **System Settings → Privacy & Security**.
2. Click the curved arrow in the menu bar. Choose **⚙︎ → Try the Example** and click **Resume**. This walkthrough uses a fictional conversation and leaves your tabs untouched.
3. Open Apple's **Terminal** in a project folder. Choose **Save Snapshot** in ReTerm. Your tabs stay open. When you're ready to return, click **Open** or **Resume** in the saved group.

<details>
<summary>Install from Terminal or build from source</summary>

The [installer](install.sh) downloads the latest release, checks the archive against GitHub's release digest and verifies the app signature. It installs into `~/Applications`, keeps one previous copy for rollback when replacing the app and launches ReTerm.

```sh
curl -fsSL https://raw.githubusercontent.com/wangmengjames/ReTerm/main/install.sh | zsh
```

To build a universal app with the Xcode command line tools, run the following commands. Quit any running copy before installing.

```sh
git clone https://github.com/wangmengjames/ReTerm.git
cd ReTerm
./build.sh install
open ~/Applications/ReTerm.app
```

</details>

## Save and return to work

| What you want to do | How it works |
| --- | --- |
| Keep working, save a reference | **Save Snapshot** records all detected Terminal tabs without interrupting them. |
| Close selected tabs | **Save & Close…** shows the list first. Review each selection and uncheck anything that must keep running. Confirm with **Save & Close Selected**. |
| Recover a conversation | Click **Resume** to run `claude --resume` or `codex resume`. If no Codex session ID was captured, **Open** brings up the Codex picker. |
| Return to a group | **Reopen All** skips entries already marked as reopened. **⌃⌥⌘T** opens the most recent closed entry still waiting to be reopened, when the shortcut is available. |
| Find an older project | Use the magnifying glass to search, pin or delete entries. ReTerm keeps up to 30 history groups. Pins are stored separately. |

**Closing a tab interrupts its processes**, including local servers, builds and active AI tasks. Save your work first. ReTerm can reopen a directory or request a saved conversation from its CLI. It cannot restore running commands, scrollback or unsaved process state. In a shared window a stopped tab may stay visible.

Recovery is best effort. ReTerm checks the folder and CLI, then looks for a matching shell or session in the new Terminal tab. A checkmark indicates a confirmed reopen. If ReTerm reports **unverified**, check Terminal before trying again to avoid duplicates. If it reports **failed**, check the original drive, folder permissions, login shell and CLI error. ReTerm also tries to restore the saved window position when it fits on a connected display.

**Antigravity CLI** uses an explicit launch UUID to request the conversation with `agy --conversation <UUID>`. Without a known ID, **New Session** starts `agy` in the original folder. ReTerm never guesses the last conversation. Verify the result in Terminal.

### What gets remembered automatically?

- **Claude Code in Terminal.app** can appear under **Closed today** even if you closed the window yourself. ReTerm must have seen the session. Empty conversations are skipped. Up to 40 automatic entries are kept per day. To switch this off, uncheck **⚙︎ → Remember Sessions I Close Myself**.
- **Codex CLI, Antigravity CLI and ordinary shells** need a snapshot or **Save & Close…** before the tab goes away.
- **Live Claude Code sessions** also appear from iTerm2, VS Code and related editors, and the Claude app. Use **Go to** where available. Sessions inside tmux can be listed but have no direct jump. Saving and reopening tabs works only in Apple's Terminal. For a Claude Code session there, right-click its live row to **Save & Finish Session…**.

## Optional AI usage

Open **⚙︎ → AI Usage & Menu Bar…**. Turn on **Monitor** for each source you want. Choose **Panel** and **Menu bar** independently. To pin a percentage, wait for a valid reading. **Icon Only** clears menu bar selections while keeping monitoring active. You can also show the count of Claude Code sessions awaiting a reply or permission.

The panel shows the **lowest remaining percentage** for each source. Click a row for all limits, sample time and available reset times. Checks run about every five minutes. Percentages disappear at reset or after 15 minutes without a fresh sample. **Plan label** changes the displayed name only. It cannot verify your subscription or change your limits.

| Source | Setup and scope |
| --- | --- |
| ChatGPT · Codex | Sign in to Codex CLI. The local app server reports Codex limits only. ChatGPT conversations may have different limits. |
| Claude Code | Turn on monitoring to query the plan with `claude auth status --json`. To receive percentages, choose **Connect Status Line…**, confirm and restart Claude Code. The optional [status line](https://code.claude.com/docs/en/statusline) integration forwards the input to your existing HUD and saves only numeric quotas and times. A new usage sample may require a normal conversation turn. |
| Claude Desktop | Reads the latest local quota sample. If none is available, ReTerm can show estimated foreground time in the desktop app today. This excludes Claude Code, browser use and long idle periods. |
| Antigravity | Requires a signed-in `agy` CLI with `agy usage --json`. Shows the Gemini model limits for Antigravity separately from Gemini Web. |
| Gemini Web · Beta | Requires the optional Chrome extension below. English, Simplified Chinese and Traditional Chinese usage pages are supported experimentally. |
| Cursor · Beta | Choose **Connect…**, sign in on Cursor's site in the separate window and click **Check usage**. Auto and API percentages depend on Cursor's dashboard. Its undocumented interface can change. **Disconnect** clears the ReTerm WebKit sign-in. |

<details>
<summary>Set up Gemini Web in Chrome 121 or later</summary>

1. On the Gemini Web row, click **Set Up Chrome… → Set Up & Show Folder**. ReTerm registers a local messaging host and reveals the **GeminiBridge** folder.
2. For an existing installation, repeat step 1 and reload the extension in Chrome. For a new installation, open `chrome://extensions`, turn on **Developer mode** and choose **Load unpacked**. Select that folder.
3. Sign in and check the [Gemini usage page](https://gemini.google.com/usage). Click **ReTerm – Gemini web usage** in Chrome to start checks. Click again to stop.

While enabled, the extension checks the usage page in a temporary background tab every five minutes. It leaves a tab open if you interact with it. **…** indicates a scheduled retry. **!** means checks are paused. Check sign-in, page language and the ReTerm installation, then click the extension again. Refresh in ReTerm rereads the most recent web sample.

</details>

## Troubleshooting

- **Can't find the icon?** Open ReTerm again from Finder or Spotlight. On a crowded display, choose **Icon Only** in the usage settings.
- **Can't control Terminal?** Check **System Settings → Privacy & Security → Automation → ReTerm**. Allow Terminal for switching, closing and positioning windows. macOS may ask again after an update.
- **Missing quota?** Open **Manage Sources**, check the sign-in and local CLI where applicable, then choose **Retry** or **Refresh All**. An unavailable reading says nothing about how much quota remains.
- **Which update?** Select **⚙︎ → Check for ReTerm Updates…** for ReTerm itself. Under **⚙︎ → Update CLI Tools**, choose **Claude Code**, **Codex** or **Antigravity**. ReTerm directs bundled versions to their parent app. For standalone tools, confirm the selected update command. ReTerm leaves tabs open. Codex may restart its own background server, so finish any pending tasks first.

Some integrations depend on local session records or third-party page layouts that may change. [Report a problem](https://github.com/wangmengjames/ReTerm/issues) with your macOS and ReTerm versions, the steps to reproduce it and a redacted screenshot.

## Privacy and local data

ReTerm reads local process and session information, including transcript excerpts for titles. History, pins and the latest Gemini Web snapshot live in `~/Library/Application Support/ReTerm`. **⚙︎ → Hide Titles & Paths** masks these details in the panel and history window for screen sharing. It leaves the underlying records and Terminal windows unchanged.

Usage monitoring is optional. Codex and Antigravity use their own tools without sending a model prompt. Cursor signs in separately. The Gemini extension sends only usage percentages, period labels and reset text to ReTerm. ReTerm checks GitHub for updates automatically at most once a day. It sends no usage readings or session history to GitHub.

<details>
<summary>Command line</summary>

Adjust the path for your installation. Session and history output can include private paths and titles.

```sh
reterm="$HOME/Applications/ReTerm.app/Contents/MacOS/ReTerm"
"$reterm" --usage          # enabled sources, without account identifiers
"$reterm" --live           # active Claude Code sessions
"$reterm" --list           # detected Terminal tabs
"$reterm" --history        # saved groups
"$reterm" --check-update   # current and latest release
```

Other commands include `--jump <session-id>`, `--finish <session-id>` and `--update-claude`. Finishing a session saves it and ends the running session.

</details>

If connected, disconnect the Claude Code status line in **AI Usage & Menu Bar** before moving or uninstalling the app. This reverses the wrapper around the original command in Claude Code’s `settings.json`. Restart Claude Code to pick up the change.

To uninstall, disconnect Cursor if connected. Remove the optional Chrome extension and its registration file at `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/io.github.reterm.gemini.json` if installed. Choose **⚙︎ → Quit ReTerm**, then remove the app. Delete `~/Library/Application Support/ReTerm` only if you also want to erase your local history and pins.
