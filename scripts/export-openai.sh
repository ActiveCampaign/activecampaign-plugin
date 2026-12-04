#!/usr/bin/env bash
# Build the ChatGPT (OpenAI) plugin package from this repo alone.
#
# The skills here are the source of truth. This script reshapes them for
# OpenAI's skill format. The listing identity (app id, publisher, descriptions)
# is openai/plugin.json, the version is the root plugin.json, and the release
# notes are the optional openai/release-notes.md.
#
# Usage:
#   scripts/export-openai.sh
# Output:
#   dist/openai/                            the unpacked package
#   dist/activecampaign-chatgpt.zip         the zip to submit (same bytes for the same commit)
#   dist/activecampaign-chatgpt.zip.sha256  its checksum
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/dist/openai"
mcp_url=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["mcpServers"]["activecampaign"]["url"])' "$root/mcp.json") \
  || { echo "no activecampaign url in mcp.json" >&2; exit 1; }
[[ -n "$mcp_url" ]] || { echo "no url in mcp.json" >&2; exit 1; }

rm -rf "$out"; mkdir -p "$out/.codex-plugin" "$out/skills"

# Manifest: listing identity from openai/plugin.json, version from plugin.json.
python3 -I - "$root/openai/plugin.json" "$root/plugin.json" "$root/openai/release-notes.md" "$out/.codex-plugin/plugin.json" <<'PY'
import json, os, sys
listing, root_manifest, notes, dst = sys.argv[1:5]
m = json.load(open(listing))
m["version"] = json.load(open(root_manifest))["version"]
if os.path.isfile(notes):
    m.setdefault("extensions", {}).setdefault("com.openai", {}).setdefault("publication", {})["release_notes"] = open(notes).read().strip()
with open(dst, "w") as f:
    json.dump(m, f, indent=2, sort_keys=True)
    f.write("\n")
PY

allowed='name description license allowed-tools metadata'
status=0
for dir in "$root"/skills/*/; do
  name=$(basename "$dir")
  dest="$out/skills/$name"; mkdir -p "$dest/agents"
  src="$dir/SKILL.md"
  compat=$(awk 'NR==1&&/^---$/{f=1;next} f&&/^---$/{exit} f&&/^compatibility:/{sub(/^compatibility: */,"");print}' "$src")

  # Frontmatter minus `compatibility` (OpenAI's validator rejects it); the
  # requirement moves into the body, right under the title.
  awk -v compat="$compat" '
    NR==1 && /^---$/ { infm=1; print; next }
    infm && /^---$/  { infm=0; print; next }
    infm && /^compatibility:/ { next }
    !infm && !done && /^# / { print; print ""; if (compat != "") print "> " compat; done=1; next }
    { print }
  ' "$src" > "$dest/SKILL.md"

  # Validate the frontmatter the way OpenAI's quick_validate.py does.
  keys=$(awk 'NR==1&&/^---$/{f=1;next} f&&/^---$/{exit} f&&/^[a-z-]+:/{sub(/:.*/,"");print}' "$dest/SKILL.md")
  for k in $keys; do
    [[ " $allowed " == *" $k "* ]] || { echo "$name: frontmatter key '$k' not allowed" >&2; status=1; }
  done
  fm_name=$(sed -nE 's/^name: *//p' "$dest/SKILL.md" | head -1)
  desc=$(sed -nE 's/^description: *//p' "$dest/SKILL.md" | head -1)
  [[ "$fm_name" == "$name" ]] || { echo "$name: name '$fm_name' doesn't match folder" >&2; status=1; }
  (( ${#fm_name} <= 64 )) || { echo "$name: name over 64 characters" >&2; status=1; }
  (( ${#desc} <= 1024 )) || { echo "$name: description over 1024 characters" >&2; status=1; }
  [[ "$desc" != *"<"* && "$desc" != *">"* ]] || { echo "$name: description contains angle brackets" >&2; status=1; }

  meta="$root/openai/$name.yaml"
  [[ -f "$meta" ]] || { echo "$name: missing openai/$name.yaml" >&2; status=1; continue; }
  { cat "$meta"; cat <<YAML

dependencies:
  tools:
    - type: "mcp"
      value: "activecampaign"
      description: "ActiveCampaign marketing automation and CRM tools"
      transport: "streamable_http"
      url: "$mcp_url"
YAML
  } > "$dest/agents/openai.yaml"
done
(( status == 0 )) || { echo "export failed validation" >&2; exit 1; }

# Reproducible zip: sorted entries, fixed mtime and zone, fixed modes, no extra fields.
find "$out" -type d -exec chmod 755 {} +
find "$out" -type f -exec chmod 644 {} +
find "$out" -exec env TZ=UTC touch -t 198001010000 {} +
zip_path="$root/dist/activecampaign-chatgpt.zip"
rm -f "$zip_path" "$zip_path.sha256"
(cd "$out" && find .codex-plugin skills -type f | LC_ALL=C sort | TZ=UTC zip -q -X -D "$zip_path" -@)
(cd "$root/dist" && { sha256sum activecampaign-chatgpt.zip 2>/dev/null || shasum -a 256 activecampaign-chatgpt.zip; } > activecampaign-chatgpt.zip.sha256)
echo "built $zip_path"
