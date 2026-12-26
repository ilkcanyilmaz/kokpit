#!/usr/bin/env python3
"""Merge the strings of the last Mac build into Kokpit/Localizable.xcstrings.

Build first (./setup.sh --test, or Xcode), then run ./Scripts/sync-strings.py [derived data folder].
New strings get their Turkish text from the code; strings that are no longer used are removed.
The script lists the strings that still need an English text and exits with 1 if there are any.
"""
from pathlib import Path
import json
import re
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
catalog = root / "Kokpit/Localizable.xcstrings"
derived = Path(sys.argv[1]) if len(sys.argv) > 1 else root / ".build"
build = derived / "Build/Intermediates.noindex/Kokpit.build/Debug/Kokpit.build/Objects-normal"


def extracted():
    """The compiler's string lists. Lists of source files that were deleted stay in the build folder; skip them."""
    for path in sorted(build.glob("*/*.stringsdata")):
        source = json.loads(path.read_text()).get("source")
        if source and Path(source).exists():
            yield path


def positional(text):
    """Number the arguments ("%@ %lld" -> "%1$@ %2$lld") as Xcode does, so that translations can reorder them."""
    pattern = re.compile(r"%(%|(?:\d+\$)?(?:@|l*[dfu]|\.\d+f))")
    plain = [m for m in pattern.finditer(text) if m[1] != "%" and "$" not in m[1]]
    if len(plain) < 2:
        return text
    numbers = {m.start(): n for n, m in enumerate(plain, 1)}
    return pattern.sub(lambda m: f"%{numbers[m.start()]}${m[1]}" if m.start() in numbers else m[0], text)


def sync(files):
    # xcstringstool also writes the file in the order Xcode uses.
    options = [option for path in files for option in ("--stringsdata", str(path))]
    subprocess.run(["xcrun", "xcstringstool", "sync", str(catalog), *options], check=True)


files = list(extracted())
if not files:
    sys.exit(f"No string lists in {build}. Build the Kokpit scheme first.")
sync(files)
data = json.loads(catalog.read_text())
missing = []
for key, entry in list(data["strings"].items()):
    if entry.get("extractionState") == "stale":
        del data["strings"][key]
        print(f"removed: {key!r}")
        continue
    if entry.get("shouldTranslate") is False:
        continue
    texts = entry.setdefault("localizations", {})
    turkish = texts.get("tr", {}).get("stringUnit", {}).get("value", positional(key))
    texts["tr"] = {"stringUnit": {"state": "translated", "value": turkish}}
    if "en" not in texts:
        missing.append(key)
catalog.write_text(json.dumps(data, ensure_ascii=False, indent=2, separators=(",", " : ")))
sync(files)
for key in missing:
    print(f"needs English: {key!r}")
sys.exit(1 if missing else 0)
