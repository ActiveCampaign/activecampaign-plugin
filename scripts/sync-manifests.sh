#!/usr/bin/env bash
# Copy the facts every client manifest shares from the root plugin.json into
# .claude-plugin/plugin.json and .cursor-plugin/plugin.json. Each target keeps
# its own client-only keys (userConfig, mcpServers, logo, displayName, ...).
#
# Usage:
#   scripts/sync-manifests.sh          rewrite the shared fields in place
#   scripts/sync-manifests.sh --check  exit 1 if any manifest differs
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
mode=write
case "${1:-}" in
  "") ;;
  --check) mode=check ;;
  *) echo "usage: scripts/sync-manifests.sh [--check]" >&2; exit 2 ;;
esac

python3 -I - "$root" "$mode" <<'PY'
import json, os, sys

root, mode = sys.argv[1:3]
SHARED = ("name", "version", "description", "author", "homepage",
          "repository", "license", "keywords")
TARGETS = (".claude-plugin/plugin.json", ".cursor-plugin/plugin.json")

with open(os.path.join(root, "plugin.json")) as f:
    source = json.load(f)
missing = [k for k in SHARED if k not in source]
if missing:
    sys.exit("plugin.json is missing shared fields: " + ", ".join(missing))

status = 0
for rel in TARGETS:
    path = os.path.join(root, rel)
    with open(path) as f:
        current = json.load(f)
    # dicts keep insertion order: existing keys stay where they are, new ones go last.
    updated = dict(current)
    for key in SHARED:
        updated[key] = source[key]
    text = json.dumps(updated, indent=2, ensure_ascii=False) + "\n"
    with open(path) as f:
        on_disk = f.read()
    if mode == "write":
        if text != on_disk:
            with open(path, "w") as f:
                f.write(text)
            print("updated " + rel)
        continue
    if text == on_disk:
        continue
    status = 1
    differs = [k for k in SHARED if current.get(k) != source[k]]
    if differs:
        for key in differs:
            print("%s: %s differs from plugin.json: %s != %s" % (
                rel, key, json.dumps(current.get(key), ensure_ascii=False), json.dumps(source[key], ensure_ascii=False)), file=sys.stderr)
    else:
        print("%s: not in the canonical format; run scripts/sync-manifests.sh" % rel, file=sys.stderr)

if status:
    print("manifests are out of sync with plugin.json; run scripts/sync-manifests.sh", file=sys.stderr)
elif mode == "check":
    print("ok: .claude-plugin and .cursor-plugin manifests match plugin.json")
sys.exit(status)
PY
