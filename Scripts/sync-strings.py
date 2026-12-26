#!/usr/bin/env python3
"""Merge the strings of the last build into the Localizable.xcstrings of the Mac app, the iPhone app and its share extension.

Build first (./setup.sh --test for the Mac, the KokpitMobile scheme for the iPhone), then run
./Scripts/sync-strings.py [derived data folder]. A target that is not built, or that changed after its last build, is
skipped with a note.
New strings get their Turkish text from the code; strings that are no longer used are removed.
The script lists the strings that still need an English text and exits with 1 if there are any.
"""
from pathlib import Path
import json
import re
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
derived = Path(sys.argv[1]) if len(sys.argv) > 1 else root / ".build"
targets = ["Kokpit", "KokpitMobile", "KokpitShare"]


def extracted(target):
    """The compiler's string lists: (list, source file) pairs of the target's newest debug build.
    Lists of source files that were deleted stay in the build folder; skip them."""
    builds = {}
    for path in derived.glob(f"Build/Intermediates.noindex/Kokpit.build/Debug*/{target}.build/Objects-normal/*/*.stringsdata"):
        source = json.loads(path.read_text()).get("source")
        if source and Path(source).exists():
            builds.setdefault(path.parents[3], []).append((path, Path(source)))
    return max(builds.values(), key=lambda pairs: max(path.stat().st_mtime for path, _ in pairs), default=[])


def compiled(path):
    """When the source of a string list was last compiled. The list itself keeps its date when its strings stay the
    same; the compiler's diagnostics file next to it is written every time."""
    log = path.with_suffix(".dia")
    return (log if log.exists() else path).stat().st_mtime


def positional(text):
    """Number the arguments ("%@ %lld" -> "%1$@ %2$lld") as Xcode does, so that translations can reorder them."""
    pattern = re.compile(r"%(%|(?:\d+\$)?(?:@|l*[dfu]|\.\d+f))")
    plain = [m for m in pattern.finditer(text) if m[1] != "%" and "$" not in m[1]]
    if len(plain) < 2:
        return text
    numbers = {m.start(): n for n, m in enumerate(plain, 1)}
    return pattern.sub(lambda m: f"%{numbers[m.start()]}${m[1]}" if m.start() in numbers else m[0], text)


def sync(catalog, files):
    # xcstringstool also writes the file in the order Xcode uses.
    options = [option for path in files for option in ("--stringsdata", str(path))]
    subprocess.run(["xcrun", "xcstringstool", "sync", str(catalog), *options], check=True)


def update(target, files):
    """Bring one catalog up to date; returns the strings without English."""
    catalog = root / target / "Localizable.xcstrings"
    sync(catalog, files)
    data = json.loads(catalog.read_text())
    missing = []
    for key, entry in list(data["strings"].items()):
        if entry.get("extractionState") == "stale":
            del data["strings"][key]
            print(f"{target}: removed: {key!r}")
            continue
        if entry.get("shouldTranslate") is False:
            continue
        texts = entry.setdefault("localizations", {})
        turkish = texts.get("tr", {}).get("stringUnit", {}).get("value", positional(key))
        texts["tr"] = {"stringUnit": {"state": "translated", "value": turkish}}
        if "en" not in texts:
            missing.append(key)
    catalog.write_text(json.dumps(data, ensure_ascii=False, indent=2, separators=(",", " : ")))
    sync(catalog, files)
    return missing


found = missing = 0
for target in targets:
    pairs = extracted(target)
    if not pairs:
        print(f"{target}: skipped, no debug build in {derived}")
        continue
    changed = sorted({source.name for path, source in pairs if source.stat().st_mtime > compiled(path)})
    if changed:
        print(f"{target}: skipped, build it again first; changed since the last build: {', '.join(changed)}")
        continue
    found += 1
    for key in update(target, [path for path, _ in pairs]):
        missing += 1
        print(f"{target}: needs English: {key!r}")
if not found:
    sys.exit("Nothing to do. Build the Kokpit or KokpitMobile scheme first.")
sys.exit(1 if missing else 0)
