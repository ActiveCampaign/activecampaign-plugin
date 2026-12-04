#!/usr/bin/env bash
# Build the ChatGPT package twice and fail unless it is reproducible and has the
# shape of the published listing: .codex-plugin/plugin.json plus skills/ only,
# with the manifest fields the listing needs.
#
# Usage: scripts/check-openai-package.sh
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
zip_path="$root/dist/activecampaign-chatgpt.zip"
sha_path="$zip_path.sha256"
status=0
fail() { echo "FAIL: $*" >&2; status=1; }

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

for n in 1 2; do
  "$root/scripts/export-openai.sh" >/dev/null || { echo "FAIL: export-openai.sh failed on build $n" >&2; exit 1; }
  [[ -f "$zip_path" && -f "$sha_path" ]] || { echo "FAIL: build $n did not write dist/activecampaign-chatgpt.zip and its .sha256" >&2; exit 1; }
  cp "$sha_path" "$work/sha$n"
  if [[ $n == 1 ]]; then cp "$zip_path" "$work/first.zip"; fi
done

if cmp -s "$work/sha1" "$work/sha2" && cmp -s "$work/first.zip" "$zip_path"; then
  echo "ok: two builds are byte-identical ($(cut -d' ' -f1 "$work/sha2"))"
else
  fail "two builds of the same commit differ: $(cut -d' ' -f1 "$work/sha1") vs $(cut -d' ' -f1 "$work/sha2")"
fi

unzip -q "$zip_path" -d "$work/pkg"

stray=$(unzip -Z1 "$zip_path" | grep -vE '^(\.codex-plugin/plugin\.json|skills/.+)$' || true)
if [[ -n "$stray" ]]; then
  fail "entries outside .codex-plugin/plugin.json and skills/: $(echo "$stray" | tr '\n' ' ')"
else
  echo "ok: only .codex-plugin/plugin.json and skills/ entries"
fi

python3 -I - "$work/pkg/.codex-plugin/plugin.json" <<'PY' || status=1
import json, sys
m = json.load(open(sys.argv[1]))
bad = []
for key in ("name", "version", "description", "author"):
    if not m.get(key):
        bad.append(key)
iface = m.get("interface") or {}
for key in ("displayName", "shortDescription", "longDescription", "developerName",
            "category", "websiteURL", "supportURL", "privacyPolicyURL", "termsOfServiceURL"):
    if not iface.get(key):
        bad.append("interface." + key)
if bad:
    print("FAIL: manifest is missing " + ", ".join(bad), file=sys.stderr)
    sys.exit(1)
want = "app-6a4fb1116fe4819198f372bd1dc45baf"
if m["name"] != want:
    print("FAIL: manifest name is %r, not %r" % (m["name"], want), file=sys.stderr)
    sys.exit(1)
print("ok: manifest has every required field and the listing name")
PY

exit $status
