# Extensions

An extension is a separate program that Kokpit starts and talks to over its
standard input and output. It can show:

- a status item in the bottom bar,
- a panel of rows and buttons, opened from that item and also shown in
  **Settings › Extensions**,
- commands in the command palette (**⌘K**),
- macOS notifications.

Kokpit draws all of this itself from the data the extension sends. Extensions
don't load code into Kokpit, so any language works.

## Installing

Each extension is a folder in `~/.config/kokpit/extensions/` (or
`$XDG_CONFIG_HOME/kokpit/extensions/`) with an `extension.json` file:

```json
{
  "id": "example",
  "name": "Example",
  "description": "What it does, shown in Settings",
  "symbol": "puzzlepiece.extension",
  "run": ["./example", "--kokpit"]
}
```

| Field | |
|---|---|
| `id` | Letters, digits, `.`, `-` and `_`. Defaults to the folder name. |
| `name` | Shown in the bottom bar help, the panel and Settings. Defaults to `id`. |
| `description` | Optional. |
| `symbol` | Optional [SF Symbols](https://developer.apple.com/sf-symbols/) name. |
| `run` | The program and its arguments. The program is an absolute path, a path starting with `~/`, a path relative to the extension folder, or a bare name looked up in `PATH`, `/opt/homebrew/bin` and `/usr/local/bin`. |

An installed extension doesn't run until it is turned on in
**Settings › Extensions**, which adds its id to the config file:

```json
{ "extensions": { "enabled": ["example"] } }
```

The config file is `~/.config/kokpit/kokpit.json`, the same file that holds
the shortcuts. Kokpit reads the folder and the file again whenever it comes to
the front.

An extension runs as your user, with the same access to your files as any
program you start yourself. Only turn on extensions you trust.

## Running

Kokpit starts the program in the extension folder with these environment
variables added:

| Variable | |
|---|---|
| `KOKPIT_EXTENSION_ID` | The extension id. |
| `KOKPIT_EXTENSION_DIR` | The extension folder. |
| `KOKPIT_EXTENSION_PROTOCOL` | `1` |

When the extension is turned off, or Kokpit quits, its standard input is
closed. The program should exit when it reads end of file. If it doesn't,
Kokpit sends `SIGTERM` after two seconds and `SIGKILL` three seconds later
(one second later when Kokpit quits).

If the program exits on its own, Kokpit starts it again after 1, 2, 5, 10, 30
and then every 60 seconds. The wait starts over after the program has run for
a minute. Lines it writes to standard error are shown under **Error output**
in Settings.

## Protocol

Each message is one line of JSON, in both directions. Unknown message types
and unknown fields are ignored, so either side can add to the protocol. A line
longer than 1 MiB is dropped.

### From Kokpit

The first line is always `hello`:

```json
{"type":"hello","protocol":1,"app":"Kokpit","version":"0.3.0","language":"en"}
```

`language` is the language Kokpit's interface uses. An extension can use it to
choose the language of its own text.

When the user picks an action, Kokpit sends `action`:

```json
{"type":"action","action":"remove","row":"folder-1","values":{"path":"/Users/me/Notes"}}
```

`row` is present when the action belongs to a panel row; `values` when the
action has a form.

### From the extension

Each message replaces the previous one of the same type, so an extension sends
its whole state again when anything changes.

**`status`**: the bottom bar item. Leave out `text`, or send it empty, to hide
the item.

```json
{"type":"status","text":"Up to date","symbol":"checkmark.circle","tone":"ok","help":"Two folders, last synced 10:42"}
```

`tone` sets the color: `neutral`, `ok`, `busy`, `warning` or `error`. A
`busy` symbol pulses.

**`panel`**: sections of rows and buttons.

```json
{"type":"panel","sections":[
  {"id":"folders","title":"Folders","footer":"Shared with all devices",
   "rows":[
     {"id":"folder-1","title":"Notes","subtitle":"~/Notes · 120 files","symbol":"folder","tone":"ok",
      "path":"~/Notes",
      "actions":[{"id":"scan","title":"Scan"},
                 {"id":"remove","title":"Remove","destructive":true,"confirm":"Stop syncing Notes?"}]}
   ],
   "actions":[{"id":"add","title":"Add Folder…","form":{
     "title":"Add a folder","submit":"Add",
     "fields":[{"id":"path","label":"Folder","kind":"folder"},
               {"id":"name","label":"Name","placeholder":"Notes","optional":true}]}}]}
]}
```

A row can have:

| Field | |
|---|---|
| `id` | Sent back as `row` with its actions. Defaults to `title`. |
| `title`, `subtitle` | Text. |
| `symbol`, `tone` | An SF Symbol and its color. |
| `path` | Adds a button that shows the file or folder in Finder. |
| `copy` | Adds a button that copies this text. |
| `actions` | Buttons. More than two are put in a menu. |

**Actions** are used in rows, at the end of a section and as palette
commands:

| Field | |
|---|---|
| `id` | Sent back as `action`. |
| `title` | The button or command title. |
| `symbol` | Optional SF Symbol. |
| `destructive` | Shown in red. |
| `confirm` | Kokpit asks this question first and sends the action only if the user agrees. |
| `form` | Kokpit asks for `fields` first and sends what the user entered as `values`. A field's `kind` is `text` or `folder` (with a **Choose…** button). Fields are required unless `optional` is `true`; `value` fills in a starting value. |

**`commands`**: actions shown in the command palette as
"*Extension name*: *title*".

```json
{"type":"commands","commands":[{"id":"scan","title":"Scan all folders"}]}
```

**`notify`**: a macOS notification. At most five per minute are shown.

```json
{"type":"notify","title":"Conflict in Notes","body":"todo.md was changed on both Macs."}
```

## A minimal extension

```sh
#!/bin/sh
read hello
echo '{"type":"status","text":"Hello","symbol":"hand.wave","tone":"ok"}'
echo '{"type":"commands","commands":[{"id":"wave","title":"Wave"}]}'
while read line; do
  echo '{"type":"notify","title":"Waved","body":"From the palette"}'
done
```

Save it as `~/.config/kokpit/extensions/hello/hello.sh`, make it executable,
add `{"name":"Hello","run":["./hello.sh"]}` as `extension.json` next to it and
turn it on in **Settings › Extensions**.
