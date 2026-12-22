"""Fail closed before the command-scoped Xcode plug-in exception."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys

# Bump only after reviewing the new package manifests, plugins and generators.
reviewed = "a03f2841a85dc029ee0333365ed0e4a953ea0e6ebbd19e66a395ccef7f679669"
lock = Path("Package.resolved").read_bytes()
if hashlib.sha256(lock).hexdigest() != reviewed:
    sys.exit("Unreviewed Package.resolved. Review the changes or use ./setup.sh --test.")

pins = {p["identity"]: p["state"]["revision"] for p in json.loads(lock)["pins"]}
paths = list(Path(sys.argv[1]).iterdir())
if sorted(p.name.lower() for p in paths) != sorted(pins):
    sys.exit("Unexpected package set. Use a clean checkout.")
for path in paths:
    git = ["git", "-C", str(path)]
    revision = subprocess.check_output(git + ["rev-parse", "HEAD"], text=True).strip()
    changes = subprocess.check_output(git + ["status", "--porcelain", "--ignored"])
    if path.is_symlink() or revision != pins[path.name.lower()] or changes:
        sys.exit(f"Unreviewed checkout: {path.name}")
    print(f"Verified {path.name} @ {revision}")
