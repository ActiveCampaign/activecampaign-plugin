#!/usr/bin/env bash
# Build the ChatGPT (OpenAI) plugin package from this repo alone.
#
# The skills here are the source of truth. This script reshapes them for
# OpenAI's skill format. The listing identity (app id, publisher, descriptions)
# is openai/plugin.json, the version is the root plugin.json, and the release
# notes are the optional openai/release-notes.md. Each skill carries its own
# copy of assets/activecampaign-icon.png, which openai/<skill>.yaml points at.
#
# A skill's references/ folder is copied beside its SKILL.md unchanged.
#
# Claude-only frontmatter keys (scripts/claude-only-keys.txt) are dropped; a skill with
# `disable-model-invocation: true` gets `policy.allow_implicit_invocation: false`.
#
# Usage:
#   scripts/export-openai.sh [source-dir [dist-dir]]
#   source-dir  holds skills/ and openai/<skill>.yaml (default: this repo)
#   dist-dir    where the package is written (default: dist/ in this repo)
# Output:
#   dist/openai/                            the unpacked package
#   dist/activecampaign-chatgpt.zip         the zip to submit (same bytes for the same commit)
#   dist/activecampaign-chatgpt.zip.sha256  its checksum
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
src="${1:-$root}"
dist="${2:-$root/dist}"
out="$dist/openai"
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
claude_only=$(tr '\n' ' ' < "$root/scripts/claude-only-keys.txt")
status=0
for dir in "$src"/skills/*/; do
  name=$(basename "$dir")
  dest="$out/skills/$name"; mkdir -p "$dest/agents" "$dest/assets"
  cp "$root/assets/activecampaign-icon.png" "$dest/assets/activecampaign-icon.png"
  # A skill's references/ folder travels with it: its SKILL.md tells the model to read those files.
  if [[ -d "$dir/references" ]]; then cp -R "$dir/references" "$dest/references"; fi
  src_md="$dir/SKILL.md"
  compat=$(awk 'NR==1&&/^---$/{f=1;next} f&&/^---$/{exit} f&&/^compatibility:/{sub(/^compatibility: */,"");print}' "$src_md")

  manual=$(awk 'NR==1&&/^---$/{f=1;next} f&&/^---$/{exit} f&&/^disable-model-invocation:[ \t]*(true|True|TRUE)[ \t]*(#.*)?$/{print "yes"}' "$src_md")

  # Frontmatter minus `compatibility` and the Claude-only keys (OpenAI's validator
  # rejects them); the compatibility requirement moves under the title.
  awk -v compat="$compat" -v keys="$claude_only" '
    BEGIN { n = split(keys, k, " "); for (i = 1; i <= n; i++) drop[k[i]] = 1 }
    NR==1 && /^---$/ { infm=1; print; next }
    infm && /^---$/  { infm=0; skip=0; print; next }
    infm && /^[A-Za-z_][A-Za-z0-9_-]*:/ { key=$0; sub(/:.*/, "", key); skip = (key in drop) }
    infm && skip { next }
    infm && /^compatibility:/ { next }
    !infm && !done && /^# / { print; print ""; if (compat != "") print "> " compat; done=1; next }
    { print }
  ' "$src_md" > "$dest/SKILL.md"

  # Validate the frontmatter the way OpenAI's quick_validate.py does.
  python3 -I - "$name" "$dest/SKILL.md" "$allowed" <<'PY' || status=1
import re, sys
try:
    import yaml
except ImportError:
    sys.exit("export needs PyYAML to read skill frontmatter (pip install pyyaml)")
name, path, allowed = sys.argv[1], sys.argv[2], sys.argv[3].split()
text = open(path, encoding="utf-8").read()
m = re.match(r"---\n(.*?\n)?---\n", text, re.S)
try:
    fm = yaml.safe_load(m.group(1) or "") if m else None
except yaml.YAMLError as e:
    sys.exit("%s: frontmatter is not valid YAML: %s" % (name, str(e).replace("\n", " ")))
fm = fm if isinstance(fm, dict) else {}
bad = []
for k in fm:
    if str(k) not in allowed:
        bad.append("%s: frontmatter key '%s' not allowed" % (name, k))
fm_name = "" if fm.get("name") is None else str(fm["name"])
desc = "" if fm.get("description") is None else str(fm["description"])
if fm_name != name:
    bad.append("%s: name '%s' doesn't match folder" % (name, fm_name))
if len(fm_name) > 64:
    bad.append("%s: name over 64 characters" % name)
if len(desc) > 1024:
    bad.append("%s: description over 1024 characters" % name)
if "<" in desc or ">" in desc:
    bad.append("%s: description contains angle brackets" % name)
for line in bad:
    print(line, file=sys.stderr)
sys.exit(1 if bad else 0)
PY

  meta="$src/openai/$name.yaml"
  [[ -f "$meta" ]] || { echo "$name: missing openai/$name.yaml" >&2; status=1; continue; }
  # A manual-only skill gets allow_implicit_invocation: false inside the one policy
  # mapping, merged into the source's own when it has one.
  python3 -I - "$name" "$meta" "$dest/agents/openai.yaml" "$manual" <<'PY' || { status=1; continue; }
import re, sys
try:
    import yaml
except ImportError:
    sys.exit("export needs PyYAML to read openai/<skill>.yaml (pip install pyyaml)")
name, meta, dst, manual = sys.argv[1:5]
text = open(meta, encoding="utf-8").read()
if text and not text.endswith("\n"):
    text += "\n"

def refuse(why):
    sys.exit("%s: openai/%s.yaml %s" % (name, name, why))

try:
    data = yaml.safe_load(text)
except yaml.YAMLError as e:
    refuse("is not valid YAML: %s" % str(e).replace("\n", " "))
lines = text.split("\n")
at = [i for i, l in enumerate(lines) if re.match(r"policy[ \t]*:", l)]
if len(at) > 1:
    refuse("has %d top-level policy keys; keep one" % len(at))
if manual:
    if not at:
        text += "\npolicy:\n  allow_implicit_invocation: false\n"
    else:
        policy = data.get("policy") if isinstance(data, dict) else None
        if policy is not None and not isinstance(policy, dict):
            refuse("has a policy that is not a mapping")
        if policy and policy.get("allow_implicit_invocation", False) is not False:
            refuse("sets policy.allow_implicit_invocation to %r, but the skill is manual-only (disable-model-invocation: true)" % policy["allow_implicit_invocation"])
        if "allow_implicit_invocation" not in (policy or {}):
            if not re.fullmatch(r"policy[ \t]*:[ \t]*(#.*)?", lines[at[0]]):
                refuse("writes policy inline; write it as an indented block so the export can add allow_implicit_invocation")
            last, indent = at[0], "  "
            for j in range(at[0] + 1, len(lines)):
                if lines[j].strip() == "":
                    continue
                if not lines[j][0].isspace():
                    break
                last = j
                if indent == "  " and lines[j].strip()[0] != "#":
                    indent = re.match(r"\s*", lines[j]).group(0)
            lines.insert(last + 1, indent + "allow_implicit_invocation: false")
            text = "\n".join(lines)
    merged = yaml.safe_load(text)
    if not isinstance(merged, dict) or (merged.get("policy") or {}).get("allow_implicit_invocation") is not False:
        refuse("did not come out with policy.allow_implicit_invocation: false")
with open(dst, "w", encoding="utf-8") as f:
    f.write(text)
PY
  { cat <<YAML

dependencies:
  tools:
    - type: "mcp"
      value: "activecampaign"
      description: "ActiveCampaign marketing automation and CRM tools"
      transport: "streamable_http"
      url: "$mcp_url"
YAML
  } >> "$dest/agents/openai.yaml"
done
(( status == 0 )) || { echo "export failed validation" >&2; exit 1; }

# Reproducible zip: sorted entries, fixed mtime and zone, fixed modes, no extra fields.
find "$out" -type d -exec chmod 755 {} +
find "$out" -type f -exec chmod 644 {} +
find "$out" -exec env TZ=UTC touch -t 198001010000 {} +
zip_path="$dist/activecampaign-chatgpt.zip"
rm -f "$zip_path" "$zip_path.sha256"
(cd "$out" && find .codex-plugin skills -type f | LC_ALL=C sort | TZ=UTC zip -q -X -D "$zip_path" -@)
(cd "$dist" && { sha256sum activecampaign-chatgpt.zip 2>/dev/null || shasum -a 256 activecampaign-chatgpt.zip; } > activecampaign-chatgpt.zip.sha256)
echo "built $zip_path"
