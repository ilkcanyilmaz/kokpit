# Privacy and access in Kokpit

[Türkçe](PRIVACY.tr.md)

## Terminal output

On a fresh install, **Settings → General → Keep the output of terminal tabs** is
off. A choice you saved earlier is kept. If you turn it on, Kokpit writes the
last 1,500 lines of your shell tabs to local plain text files. Passwords and
access keys printed on the screen can end up in that text.

Closing a tab deletes its record. Turning the setting off makes Kokpit try to
delete all the terminal output it has saved. If that fails, you can try again in
Settings. Shell history, Claude Code conversation files, backups and the memory
of an open terminal are managed separately.

The default workspace is under `~/Library/Application Support/Kokpit/`.
`workspace.json` can contain project paths, tab details and browser addresses.
Kokpit saves the workspace, the records in `scrollback/` and the phone key with
read and write permission for the file's owner only. These permissions do not
protect against other processes running as the same macOS user. Do not share
these files when you report a bug.

Claude tabs reach the built-in browser through a server that only listens on this
Mac. Its address and a separate key for each tab are kept in `run/shared/` with
the same file permission, so that a conversation Claude moved to the background
can reconnect after Kokpit restarts. Closing a tab deletes its key.

## Files panel

Text you edit in the Files panel but have not saved is backed up as plain text in
the workspace's `drafts/` folder, so that it is not lost if Kokpit closes. This
includes secret files such as `.env`. The backup is written with read and write
permission for the file's owner only. It is deleted when you save the file or
close the tab without saving.

The Markdown preview downloads images from the internet only when you press
**Load**. Claude's tool for showing a file opens it in the panel and does not
return its contents to Claude.

## Updates

A Kokpit built from source does not check for updates. The signed version asks,
on one of its first launches, whether it should check for updates automatically.
If you allow it, it downloads the `appcast.xml` file from GitHub once a day. That
request carries only the versions of Kokpit and Sparkle; no system or hardware
information is sent. A new version is installed after its EdDSA signature and
Developer ID signature are verified, and with your approval unless you chose
automatic installation in the update window. You can change your choice under
**Settings → General → Updates**.

## Claude accounts and limits

New account folders are independent by default. If you turn on sharing under
**Settings → Accounts**, the listed files and folders are linked to the main
account's `~/.claude` directory with symbolic links. For example, a change in a
shared `settings.json` affects both accounts. Links that were set up earlier are
kept.

**Live limit check** is off on a fresh install. While it is off, Kokpit shows the
last local measurement. If you turn it on, Kokpit refreshes the usage figures by
running `/usage` through Claude Code about every five minutes. This uses the
internet connection.

## Claude turn history

**Settings → General → Record file changes per turn** is off by default. When it
is on, Kokpit can write uncommitted content to the project's local Git object
store so that you can compare and undo changes. The list of turns is cleared when
the app closes. The Git objects can remain longer. Turning the setting off stops
new turns from being recorded.

Kokpit leaves `.env` files and common key files out of the snapshot. Do not track
your project's own secret files with Git, and add them to `.gitignore`.

## Browser and cookies

Kokpit keeps browser data separate for each account. Projects that use the same
account share the same WebKit data. The account assigned to a project determines
that project's browser. A Claude tab opened with a different account cannot
control the project's browser through Kokpit's local browser tools. This check
does not isolate commands that run in the shell.

Claude's browser tools use the open page with your session: they read, click and
type. The values of password, one-time code and card fields are hidden in the
tool output; screenshots and page text are not filtered. The file upload tool
uploads files from the project folder and from folders you added under
**Settings → Browser** without asking. For a file in any other folder it shows
you the file and the site and asks first. It refuses hidden files and the app
data in `~/Library` (files in iCloud Drive can be asked for). The `Meta+v` key pastes the text
on the system clipboard into the page. The inspection tool can read the structure
of the page on any site; it does not return cookies, data stored by the site or
hidden fields. The JavaScript tool is off at first except on localhost. If you
turn it on under **Settings → Browser**, Claude can send requests in your name on
sites you are signed in to and read the data those sites store.

Files downloaded in the browser are saved to the Downloads folder. While they
download, they are kept in the macOS temporary folder; if Kokpit closes during a
download, a partial file can remain there. Claude can also download a file by
clicking a link, and it sees the path of the file. A downloaded file carries the
macOS mark that shows it came from the internet.

Claude's device tools see the screen of the iOS simulator or Android emulator in
the side panel, tap on it and type. Personal information in screenshots is not
filtered. Typed text can pass through the device's clipboard. The **Stop** button
in the device tab turns this access off for Claude in that project. These
tools act only on the devices that are open in that project.

Check the target account and the sites under **Settings → Browser**. Choosing a
site can include its subdomains. Imported cookies can grant signed-in access.
During an import from Chrome, a temporary copy of the database is created, and
Kokpit tries to delete it at the end. macOS opens the Chrome folder to Kokpit only
after you choose it yourself. That permission covers everything in the folder, not
only the cookies, stays after Kokpit quits and also applies to terminal commands.
If you grant Full Disk Access for Safari, the permission can also apply to terminal
commands. Remove it after the import if you no longer need it.

For newer imports, **Delete imported cookies** deletes the records whose domain,
path and cookie name match. A cookie that was renewed with the same identity is
deleted too. Older versions recorded only the site names, so all cookies of the
older sites named in the confirmation are deleted. This does not clear the source
browser, other accounts or the sites' local storage. To end a session for
certain, sign out of the service itself.

When you remove an account, **Clear browser data and remove** clears that
account's Kokpit cookies and site data. The Claude account folder and the data in
the source browser are kept.

## Access from the phone

Access is off by default. When it is on, a paired phone can see all projects,
terminal output and conversations, and can run commands in the terminal. Give
access only to devices you trust.

- Tailscale must be running on the Mac, and its command line tool is required.
  Kokpit compares the local Tailscale status with the address of the active
  tunnel. If this cannot be verified, listening and output capture stop. The
  network status is checked about every 10 seconds.
- In this version, the phone and the Mac use TLS over Tailscale with a key
  derived from the pairing key. Update the Mac app first, then the iPhone app.
  The unencrypted WebSocket connection of the previous version is not supported.
- While access is on and the server is running on the verified address, temporary
  files for the terminal stream and the last 384 KiB per tab in memory can be
  kept, even when no phone is connected. This does not depend on the setting for
  keeping terminal output. If the app quits unexpectedly, the temporary files can
  remain until the next launch.
- The pairing code is a password. Prefer the QR code. If you copy the link to the
  clipboard, other apps and clipboard managers can read it. If Kokpit stays open
  and the clipboard has not changed, it is cleared after 60 seconds. The code
  itself stays valid.
- The Mac keeps the key in the `remote-token` file. On the iPhone, new pairings
  are written only to a Keychain item that can be read while the device is
  unlocked.
- Turning access off under **Settings → Remote access** drops the connections and keeps
  the key. If you lost the phone or the code was shared, use **Reset pairing** to
  cancel all earlier pairings. If the new key cannot be saved, access stays off.
  Reset again once the problem is fixed.
- **Pairing without a code** is off by default. While it is on, the Mac listens
  for pairing requests on the port one above the phone connection port (47616 by
  default), on its Tailscale address only. Every request is shown on the Mac, and
  the key is sent only after you approve it. A device that was not approved cannot
  ask again for one minute. The key is encrypted with a secret derived from the
  temporary X25519 keys of the two ends. The Mac also announces its name and
  Tailscale address with Bonjour on the local network it is connected to; everyone
  on the same network can see this.
- **Connect to Kokpit on other Macs** (Settings → Remote access) is off by default. While it is on, this Mac connects to Kokpit on
  the Macs it is paired with over the same path as the phone (Tailscale, TLS). It
  can see the projects, terminal output and changes on that Mac, and can type into
  its terminals. The pairing keys are kept in the `remote-macs` file, readable only
  by its owner. When the Syncthing status is on, Kokpit reads the GUI key from this
  Mac's Syncthing configuration file and asks only its local address.
- The iPhone share extension reads the pairing keys from the Keychain group it
  shares with the app. Images that cannot be sent to the Mac right away wait in
  the app's shared folder (App Group); they are deleted when they are sent, when
  you delete them or when you remove that Mac's pairing. Shared images are saved
  to a temporary folder on the Mac (`kokpit-birakilan`). The project name and
  title of open Claude tabs are given to iOS as share sheet suggestions. A
  suggestion is deleted when its tab closes or, if the app was closed at that
  moment, the next time it connects to the Mac.
