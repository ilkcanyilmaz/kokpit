<p align="center">
  <img src="Kokpit/Assets.xcassets/AppIcon.appiconset/icon_128.png" width="84" alt="">
</p>

<h1 align="center">Kokpit</h1>

<p align="center">
  <strong>Run Claude Code, review the diff and preview your app in one Mac window.<br>Answer Claude from your iPhone when you step away.</strong>
</p>

<p align="center">
  <a href="https://github.com/ilkcanyilmaz/kokpit/releases/latest"><strong>Download for Mac</strong></a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="#watch-the-workflow">12-second tour</a> ·
  <a href="#on-your-iphone">iPhone companion</a> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="docs/releases/v0.4.0.md">Release notes</a>
</p>

[![Kokpit on macOS showing a Claude Code session and a local hiking app preview alongside the project sidebar](docs/media/browser.png)](docs/media/browser.png)

**macOS 26+** · **iOS 26+ companion (experimental)** · **Native SwiftUI** · **English and Turkish interface** · **MIT**

Kokpit keeps terminals and Claude Code sessions together by project. A side panel
next to them holds the diff, your files, a browser, a phone simulator or another
terminal. Ask Claude for a change, inspect the lines it touched and open
localhost in the same window. The shell, files and Git tools work without a
Claude account.

## Watch the workflow

In *Patika*, a fictional trail guide, the task is to add elevation and a save
button to a route card. Watch the prompt turn into a diff, check the tests in
the side panel and open the finished card.

![Four steps in Kokpit. Enter a request, inspect the RouteCard diff, run tests beside the session and preview the result in the built-in browser.](docs/media/kokpit.gif)

*Captured in an isolated copy of Kokpit. Projects, identities, usage limits and
terminal output are demo data. The Git diff and local web page come from the
sample project shown here.* [View stills](#inside-the-workspace)

## Inside the workspace

| [![File list and line changes in the side panel](docs/media/changes.png)](docs/media/changes.png) | [![File tree and code editor in the side panel](docs/media/files.png)](docs/media/files.png) |
| --- | --- |
| **Review** · <kbd>⌘</kbd> <kbd>D</kbd><br>Check file by file what changed since the last commit, on the branch or in one Claude turn. | **Files** · <kbd>⌘</kbd> <kbd>E</kbd><br>Read and edit code with changed lines marked, without leaving the window. |
| [![Claude Code beside a terminal with test results](docs/media/split.png)](docs/media/split.png) | [![Branch list, commit graph and uncommitted files](docs/media/history.png)](docs/media/history.png) |
| **Side by side** · <kbd>⌘</kbd> <kbd>&#92;</kbd><br>Keep a test runner next to a conversation. | **Git** · <kbd>⌘</kbd> <kbd>Y</kbd><br>Follow a branch, inspect a commit or right-click to pull, push and merge. |

- **Work in parallel.** Open a task in its own Git worktree with **⇧⌘T**. Use **⌘K** to find an open tab, a previous conversation or a saved prompt. Drop files and images straight into a terminal.
- **Manage branches.** Open the Git area with **⌘Y** and right-click a branch to check it out, pull, push, merge or rebase. **Push…** lists the commits and files before anything is sent. There is no force push.
- **Keep accounts distinct.** Choose a default Claude account per project or a different account for a tab. Colored indicators identify the account in use.
- **Read and edit files.** Open the file panel with **⌘E**, a file by name with **⌘P** or search the project with **⇧⌘F**. Code is highlighted and Markdown is rendered. If Claude changes a file you are editing, nothing is overwritten until you choose.
- **Preview a change.** Open the browser with **⌘B**. Select an element to send its context to Claude. Claude can click, type and check the page itself, and you can take back control at any time.
- **Try it on a phone.** Open iOS simulators and Android emulators in the side panel with **+**, each in its own tab. **Run** starts the project's own command, and Claude can tap, type and take screenshots on the device. iOS needs Xcode; Android needs Android Studio with a virtual device.
- **Pick up where you left off.** Reopen project tabs and resume Claude conversations. Shell tabs start new processes. Optional saved output is read-only.
- **Open projects on another Mac.** Add a project from another Mac to the sidebar. Its tabs run on that Mac while you see the terminal and type here. Both Macs need Kokpit and the same Tailscale network. Turn it on in **Settings → Remote access**; it is off by default.
- **Set your own shortcuts.** Change Kokpit's shortcuts in **Settings → Shortcuts**, or set one that shows and hides Kokpit from any app.
- **Add extensions.** An extension is a separate program that shows its status in the bottom bar, a panel of rows and buttons, and commands in **⌘K**. Turn it on in **Settings › Extensions**. See [docs/EXTENSIONS.md](docs/EXTENSIONS.md) to write one.

## On your iPhone

The **experimental** iPhone companion connects to Kokpit on your Mac over your
private Tailscale network. Claude keeps working on the Mac. The phone shows
what it is doing and lets you answer when it asks.

| [![Sessions grouped by project with their status](docs/media/iphone-sessions.png)](docs/media/iphone-sessions.png) | [![A Claude conversation with tool calls and test results](docs/media/iphone-chat.png)](docs/media/iphone-chat.png) | [![Claude asks for permission to run a build command](docs/media/iphone-question.png)](docs/media/iphone-question.png) | [![A live terminal with test output](docs/media/iphone-terminal.png)](docs/media/iphone-terminal.png) |
| --- | --- | --- | --- |
| **Sessions**<br>See which tab is working, waiting or done. | **Conversation**<br>Follow Claude's replies and tool calls live. | **Questions**<br>Approve a command or pick an answer. | **Terminal**<br>Watch output and send keys. |

- **Stay in the loop.** Filter tabs by *waiting*, *working* or *done*. Open a tab to follow the conversation as it streams.
- **Answer without walking back.** Permission requests and multiple-choice questions appear as cards. Your choice goes straight to the Mac.
- **Send the next prompt.** Type a prompt or use the one Claude suggests. Switch the model or effort for the next turn.
- **Use the terminal.** Shell tabs stream live. Arrow, Esc, Tab and Ctrl-C keys sit above the keyboard. The Mac tab can shrink to fit the phone.
- **Check your limits.** Usage for each Claude account, read on the Mac.
- **Switch accounts.** Tap the account next to a project to change it. Open Claude tabs can move along with their conversation, or start a new one.
- **Share a screenshot.** Use **Share → Kokpit** to drop an image into a tab's prompt on the Mac. Open Claude tabs appear as suggestions in the share sheet.
- **Pair several Macs.** Switch between them from the title. Macs on the same Wi-Fi or tailnet can be paired without the QR code, after you allow it on the Mac.

*Screenshots use the built-in demo mode with fictional projects and accounts.
See [iPhone setup](#iphone-setup).*

## macOS quick start

You need a Mac with macOS 26 or later.

1. Download the DMG from the [latest release](https://github.com/ilkcanyilmaz/kokpit/releases/latest).
2. Open it and drag **Kokpit** to **Applications**.
3. Open Kokpit and choose a project folder with **⌘O**. **⌥⌘T** opens a shell.
   **⌘T** starts Claude Code, which you install and sign in to separately.

The app is signed and notarized by Apple. It can check for updates once a day
if you allow it, or on request from **Kokpit → Check for Updates…**.
Git features need Apple's command line tools (`xcode-select --install`).

Kokpit follows the system language: Turkish on a Turkish Mac, English on any
other. You can choose one yourself in **Settings → General → Language**.
Version 0.2.0 is in Turkish only.

## Build from source

Use macOS 26 or later, full Xcode with the macOS 26 SDK or newer, Git and
XcodeGen. Open Xcode once to finish installing its tools. The test scripts use
`/usr/bin/python3`. The macOS target does not require Go, TailscaleKit, a paid
developer account or a Claude login. Install and sign in to Claude Code separately
to use Claude sessions.

Clone the repository or unpack the source. From its root, install XcodeGen if
needed and generate the project.

```sh
brew install xcodegen
./setup.sh
open Kokpit.xcodeproj
```

1. Select the **Kokpit** scheme and **My Mac**. Build with **⌘B**.
2. If Xcode pauses at **SwiftTermBuildInfoPlugin**, open the build issue and
   review the [plug-in and generator](#dependency-review). Enable the plug-in
   for SwiftTerm if you trust that revision, then build again. A new revision
   can require a new approval.
3. Run with **⌘R**. Choose a project folder with **⌘O**. Use the arrow beside
   **+** and choose **Terminal** for a shell. **⌘T** starts Claude Code.

To run the Mac suite with normal Xcode plug-in validation, use
`./setup.sh --test`. If validation stops the build, approve the reviewed
plug-in in Xcode first. The script uses a temporary test home and workspace.
It does not install Kokpit in Applications. Running the app normally from
Xcode shares local data with an installed copy. A build from source does not
check for updates.

## Try the demo

Run `./Examples/create-demo.sh` from the source directory. It prints the path
of a new temporary Git repository with a task counter and a local baseline
commit. This exercise is separate from the Patika tour. It uses a fictional
author and has no remote.

1. In Kokpit, press **⌘O**, then **⇧⌘G** and paste the printed path. Open the folder.
2. Press **⌥⌘T** and run `./count.sh`. It should print `2`.
3. Run `printf '%s\n' '[ ] Write a test' >> tasks.txt` once. Run `./count.sh`
   again. The result should be `3`.
4. Press **⌘D** for **Changes** and select `tasks.txt`. You should see
   one added line. In the terminal, `git diff -- tasks.txt` shows the same change.
5. If you have Claude Code installed and signed in, press **⌘T**. Ask
   “Explain how count.sh counts tasks without changing any files.”
   This uses your Claude account and may consume usage.

For a fresh copy, run the script again. Remove the demo project from the
sidebar and delete its temporary folder in Finder when finished.

## Before using real projects

Terminal recording, sharing settings with a new account, live limit checks and
phone access start off on a fresh install. Projects using the same account share
browser data. Importing a cookie can give a Claude session access to a signed-in
site. Review [data storage and deletion](PRIVACY.md) before importing anything.

The iPhone companion can send terminal commands to your Mac. It stays off until
you turn on phone access.

## iPhone setup

The companion is **experimental**. Pairing and reconnecting after a Mac restart
were tested on an iPhone 16 Pro. Network loss and Mac sleep are not fully tested.
Install the beta from [TestFlight](https://testflight.apple.com/join/57TTeSfM),
or build it yourself as described below. The TestFlight build is named
**Kokpit Remote**.

The app is in Turkish on a Turkish iPhone and in English on any other. You can
change this in the iPhone's settings for the app, under **Language**; the share
sheet always follows the language of the iPhone. Versions before 0.3.0 are in
Turkish only.

The phone app does not work on its own: it controls Kokpit running on your Mac.
Before installing it, [download the Mac app](#macos-quick-start) on a Mac with
macOS 26 or later. Without a Mac, tap **No Mac? Try the demo** on the pairing
screen to try the app with sample sessions.

**You need**

- The [Mac app](#macos-quick-start), running on your Mac.
- To build the phone app yourself instead of using TestFlight: Xcode with the iOS 26 SDK, [Go](https://go.dev/dl) 1.27.4 or newer, and an
  iPhone with iOS 26 or later. A free Apple ID is enough to install on your
  own phone, but the app then expires after 7 days and needs reinstalling.
- [Tailscale](https://tailscale.com) on the Mac, including its command-line tool.
  The phone joins the same tailnet with the Tailscale app, or with the
  Tailscale built into Kokpit.

**Build and install** (skip this with TestFlight)

1. Build the embedded Tailscale framework once. It is compiled from a pinned
   [libtailscale](https://github.com/tailscale/libtailscale) revision and is not
   stored in the repository.

   ```sh
   ./Scripts/build-tailscalekit.sh
   ./setup.sh
   open Kokpit.xcodeproj
   ```

2. Select the **KokpitMobile** scheme and your iPhone. In the target's
   **Signing & Capabilities**, choose your team. If Xcode reports that the
   bundle identifier is taken, set the target's `KOKPIT_APP_ID` build setting
   to your own, for example `com.yourname.kokpit`. The share extension and the
   app group (`group.<KOKPIT_APP_ID>`) follow it. Running `./setup.sh` again
   resets these choices.
3. Run with **⌘R**. Trust the developer profile on the phone under
   **Settings → General → VPN & Device Management** if iOS asks.

**Pair**

1. On the Mac, open **Kokpit → Settings → Remote access** and turn on
   **Allow access from phones and Macs**. Kokpit listens only on the Mac's
   Tailscale address.
2. Choose **Show pairing code**. On the phone, tap **Scan QR code**
   and scan the code. Without a camera, copy the pairing link on the Mac and
   paste it under **Pair with a link**.
3. The phone stores the key in its Keychain and reconnects on its own.
   If you lose the phone, choose **Reset pairing…** on the Mac.

To pair without the code, also turn on **Let phones ask to pair without a code**
on the Mac. The phone then lists the Mac under **Macs on the network**: on the same
Wi-Fi, through the Tailscale built into Kokpit, or through a Mac it is already
paired with. Tap it and choose **Allow** in the window that opens on the Mac.
Add more Macs from the Mac name at the top of the session list.

Anyone who has the code and can reach your tailnet can control the Mac. Do not
share it. Update the Mac app before the iPhone app: a newer Mac accepts an
older iPhone app, but not the other way around. A Mac app without English sends
its messages to the phone in Turkish.

**Keep-awake and sleep from the phone**

The phone menu shows the Mac's **Always awake** setting and has **Put Mac to
sleep…**. Sleep works without extra setup, but only while Always awake is off.
Changing Always awake needs administrator rights.
On the Mac, Kokpit asks for your password. The phone cannot do that, so it
shows a notice instead, unless you allow exactly these two commands
without a password:

```sh
sudo visudo -f /etc/sudoers.d/kokpit-keep-awake
```

Add this line, with your macOS short user name (`id -un`) in place of
`yourname`:

```text
yourname ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

To undo it, run `sudo rm /etc/sudoers.d/kokpit-keep-awake`.

To try the interface without a Mac, tap **No Mac? Try the demo** on the first
screen. In a simulator you can also pass the `-demo` launch argument
(**Product → Scheme → Edit Scheme → Arguments**). The demo shows fictional
projects and sends nothing anywhere.

## Community

[Contributing](CONTRIBUTING.md) · [Private security reports](SECURITY.md) · [macOS checks](.github/workflows/macos.yml) · [Release notes](docs/releases/v0.4.0.md)

For a bug report, include the Kokpit version or commit, OS version and a minimal example.
Leave out raw terminal output, cookies, pairing codes and account details.

## Dependency review

[SwiftTerm 1.99.6](https://github.com/migueldeicaza/SwiftTerm/tree/2ac12e98beadedc67cd56e622285a38f369075b8)
provides the terminal emulator. Its
[build plug-in](https://github.com/migueldeicaza/SwiftTerm/blob/2ac12e98beadedc67cd56e622285a38f369075b8/Plugins/SwiftTermBuildInfoPlugin/plugin.swift)
runs a [generator](https://github.com/migueldeicaza/SwiftTerm/tree/2ac12e98beadedc67cd56e622285a38f369075b8/Sources/SwiftTermBuildInfoGenerator)
that reads SwiftTerm Git metadata and terminal capability definitions.
It generates `SwiftTermBuildInfo.swift` and `SwiftTermTerminfo.swift` at build time.

- [project.yml](project.yml) pins SwiftTerm. [Package.resolved](Package.resolved)
  pins all four Git revisions. Run `./setup.sh` after regenerating the project
  or changing branches. It restores the lock inside the ignored Xcode project.
- [Mac CI](.github/workflows/macos.yml) runs `./setup.sh --test-reviewed`.
  This explicit mode checks the lock digest, checkout set, revisions and working
  trees before passing `-skipPackagePluginValidation` to **one build command**.
  The flag applies to **all** package plug-ins in that build. It does not change
  Xcode preferences. Use normal validation if you have not reviewed the code.
- To update a dependency, review the package manifests, plug-ins, generator
  sources and license changes. Resolve the new graph in a separate copy.
  Update the root lock, test with normal approval, then update the digest in
  [the verifier](Scripts/check-reviewed-packages.py) using
  `shasum -a 256 Package.resolved`. Review these changes together.
- If verification fails, try a clean checkout and investigate any differences.
  Do not disable plug-in validation globally.

## License

[MIT](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES) · [Roadmap](ROADMAP.md) · [Code of conduct](CODE_OF_CONDUCT.md)
