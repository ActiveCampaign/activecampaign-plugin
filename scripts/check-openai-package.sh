#!/usr/bin/env bash
# Build the ChatGPT package twice and fail unless it is reproducible and has the
# shape of the published listing: .codex-plugin/plugin.json plus skills/ only,
# with the manifest fields the listing needs and an icon file for every icon
# each skill's agents/openai.yaml declares. No packaged SKILL.md may keep a
# Claude-only key, and only a skill with `disable-model-invocation: true` may
# carry `policy.allow_implicit_invocation: false`. The same rules are checked on
# the fixture skills in tests/openai-export, which set every key.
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

python3 -I - "$root" "$work/pkg" <<'PY' || status=1
import os, re, sys
root, pkg = sys.argv[1:3]
bad = []
for skill in sorted(os.listdir(os.path.join(root, "skills"))):
    base = os.path.join(root, "skills", skill)
    text = open(os.path.join(base, "SKILL.md"), encoding="utf-8").read()
    named = set(re.findall(r"references/[A-Za-z0-9_./-]*[A-Za-z0-9_]\.md", text))
    held = {}
    for dirpath, _, names in os.walk(os.path.join(base, "references")):
        for name in names:
            path = os.path.join(dirpath, name)
            held[os.path.relpath(path, base)] = path
    for rel in sorted(named - set(held)):
        bad.append("%s: SKILL.md names %s, which is not in the skill" % (skill, rel))
    for rel, path in sorted(held.items()):
        packed = os.path.join(pkg, "skills", skill, rel)
        if not os.path.isfile(packed) or open(packed, "rb").read() != open(path, "rb").read():
            bad.append("%s: %s is missing from the ChatGPT package or differs from the source" % (skill, rel))
    packed_refs = os.path.join(pkg, "skills", skill, "references")
    for dirpath, _, names in os.walk(packed_refs):
        for name in names:
            rel = os.path.relpath(os.path.join(dirpath, name), os.path.join(pkg, "skills", skill))
            if rel not in held:
                bad.append("%s: the ChatGPT package holds %s, which is not in the skill" % (skill, rel))
for line in bad:
    print("FAIL: " + line, file=sys.stderr)
if bad:
    sys.exit(1)
print("ok: every references/ file a SKILL.md names exists, and the package holds the skill's references unchanged")
PY

python3 -I - "$work/pkg" "$zip_path" <<'PY' || status=1
import os, struct, sys, zipfile
import yaml
pkg, zip_path = sys.argv[1:3]
entries = zipfile.ZipFile(zip_path).namelist()
bad = []
for skill in sorted(d for d in os.listdir(os.path.join(pkg, "skills"))):
    base = os.path.join(pkg, "skills", skill)
    meta = yaml.safe_load(open(os.path.join(base, "agents", "openai.yaml"), encoding="utf-8")) or {}
    iface = meta.get("interface") or {}
    declared = set()
    for key in ("icon_small", "icon_large"):
        rel = iface.get(key)
        if not isinstance(rel, str) or not rel:
            bad.append("%s: interface.%s is not declared" % (skill, key))
            continue
        norm = os.path.normpath(rel)
        if not rel.startswith("./") or norm.startswith("..") or os.path.isabs(norm):
            bad.append("%s: interface.%s %r must start with ./ and stay inside the skill" % (skill, key, rel))
            continue
        declared.add("skills/%s/%s" % (skill, norm))
        path = os.path.join(base, norm)
        if not os.path.isfile(path):
            bad.append("%s: interface.%s %r is not in the zip" % (skill, key, rel))
            continue
        if os.path.getsize(path) > 5 * 1024 * 1024:
            bad.append("%s: %s is over 5 MiB" % (skill, norm))
        head = open(path, "rb").read(24)
        if not norm.endswith(".png") or head[:8] != b"\x89PNG\r\n\x1a\n":
            bad.append("%s: %s is not a PNG file named .png" % (skill, norm))
            continue
        w, h = struct.unpack(">II", head[16:24])
        if w != h or not 48 <= w <= 4096:
            bad.append("%s: %s is %dx%d, not a square between 48 and 4096 pixels" % (skill, norm, w, h))
    stray = [e for e in entries if e.startswith("skills/%s/assets/" % skill) and e not in declared]
    if stray:
        bad.append("%s: files in assets/ that no icon field declares: %s" % (skill, " ".join(stray)))
for line in bad:
    print("FAIL: " + line, file=sys.stderr)
if bad:
    sys.exit(1)
print("ok: every skill declares icon_small and icon_large, and each file is in the zip")
PY

invocation_check() {
python3 -I - "$1" "$2" "$root/scripts/claude-only-keys.txt" "$3" <<'PY'
import os, re, sys
import yaml
src, pkg, keys_file, label = sys.argv[1:5]
claude_only = open(keys_file).read().split()

def frontmatter(path):
    m = re.match(r"---\n(.*?\n)?---\n", open(path, encoding="utf-8").read(), re.S)
    fm = yaml.safe_load(m.group(1) or "") if m else None
    return fm if isinstance(fm, dict) else {}

bad, manual, other = [], 0, 0
for skill in sorted(os.listdir(os.path.join(src, "skills"))):
    is_manual = frontmatter(os.path.join(src, "skills", skill, "SKILL.md")).get("disable-model-invocation") is True
    manual, other = manual + is_manual, other + (not is_manual)
    packed = os.path.join(pkg, "skills", skill)
    kept = [k for k in frontmatter(os.path.join(packed, "SKILL.md")) if k in claude_only]
    if kept:
        bad.append("%s: packaged SKILL.md still has %s" % (skill, ", ".join(kept)))
    packed_yaml = os.path.join(packed, "agents", "openai.yaml")
    policy_keys = len(re.findall(r"^policy[ \t]*:", open(packed_yaml, encoding="utf-8").read(), re.M))
    if policy_keys > 1:
        bad.append("%s: agents/openai.yaml has %d policy keys; YAML readers silently drop all but the last" % (skill, policy_keys))
    packed_meta = yaml.safe_load(open(packed_yaml, encoding="utf-8")) or {}
    policy = packed_meta.get("policy") or {}
    source_meta = yaml.safe_load(open(os.path.join(src, "openai", skill + ".yaml"), encoding="utf-8")) or {}
    for key, value in source_meta.items():
        if key == "policy" and is_manual and isinstance(value, dict):
            lost = [k for k, v in value.items() if k not in policy or policy[k] != v]
            if lost:
                bad.append("%s: packaged policy dropped or changed %s from openai/%s.yaml" % (skill, ", ".join(lost), skill))
        elif packed_meta.get(key) != value:
            bad.append("%s: packaged agents/openai.yaml changed %s from openai/%s.yaml" % (skill, key, skill))
    if is_manual and policy.get("allow_implicit_invocation") is not False:
        bad.append("%s: manual-only skill lacks policy.allow_implicit_invocation: false" % skill)
    if not is_manual and "allow_implicit_invocation" in policy:
        bad.append("%s: model-invocable skill has policy.allow_implicit_invocation" % skill)
if label == "fixture" and not (manual and other):
    bad.append("fixture needs a manual-only and a model-invocable skill, has %d and %d" % (manual, other))
for line in bad:
    print("FAIL: " + line, file=sys.stderr)
if bad:
    sys.exit(1)
print("ok: %s: no Claude-only keys packaged; policy only on the %d manual-only skill(s)" % (label, manual))
PY
}
invocation_check "$root" "$work/pkg" skills || status=1

"$root/scripts/export-openai.sh" "$root/tests/openai-export" "$work/fixture-dist" >/dev/null \
  || { echo "FAIL: export-openai.sh failed on tests/openai-export" >&2; exit 1; }
unzip -q "$work/fixture-dist/activecampaign-chatgpt.zip" -d "$work/fixture-pkg"
invocation_check "$root/tests/openai-export" "$work/fixture-pkg" fixture || status=1

if "$root/scripts/export-openai.sh" "$root/tests/openai-export-conflict" "$work/conflict-dist" >/dev/null 2>"$work/conflict.err"; then
  fail "export-openai.sh packaged a manual-only skill whose openai yaml sets allow_implicit_invocation: true"
elif grep -q "manual-conflict.*allow_implicit_invocation" "$work/conflict.err"; then
  echo "ok: export refuses a manual-only skill whose openai yaml contradicts the policy"
else
  fail "export-openai.sh failed on the conflicting fixture without naming the skill and key: $(tr '\n' ' ' < "$work/conflict.err")"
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
# OpenAI's listing limits: a short description of at most 30 characters, a long one of at most 4,000, and at
# most 3 unique starter prompts of at most 128 characters each with no @mention.
limits = []
if len(iface["shortDescription"]) > 30:
    limits.append("interface.shortDescription is %d characters, the limit is 30" % len(iface["shortDescription"]))
if len(iface["longDescription"]) > 4000:
    limits.append("interface.longDescription is %d characters, the limit is 4000" % len(iface["longDescription"]))
prompts = iface.get("defaultPrompt") or []
if len(prompts) > 3 or len(set(prompts)) != len(prompts):
    limits.append("interface.defaultPrompt must hold at most 3 unique prompts, has %d" % len(prompts))
for prompt in prompts:
    if len(prompt) > 128 or "@" in prompt:
        limits.append("interface.defaultPrompt %r is over 128 characters or has an @mention" % prompt)
if limits:
    print("FAIL: " + "; ".join(limits), file=sys.stderr)
    sys.exit(1)
want = "app-6a4fb1116fe4819198f372bd1dc45baf"
if m["name"] != want:
    print("FAIL: manifest name is %r, not %r" % (m["name"], want), file=sys.stderr)
    sys.exit(1)
print("ok: manifest has every required field, the listing name and the listing limits")
PY

exit $status
