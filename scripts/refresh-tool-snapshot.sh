#!/usr/bin/env bash
# Rebuild tools/server-tools.txt, tools/exposed-tools.txt, tools/tool-definitions.json and tools/output-schemas.json from one commit of ac-mcp-server, read from git objects only.
# Needs git and uv. Usage: scripts/refresh-tool-snapshot.sh <path-to-ac-mcp-server> [ref]   (ref defaults to origin/main)
set -euo pipefail
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
server=${1:?usage: $0 <path-to-ac-mcp-server> [ref]}
ref=${2:-origin/main}
dirs=(tests/mcp/contracts/dedicated/ tests/mcp/contracts/projected/)
git -C "$server" fetch -q origin
sha=$(git -C "$server" rev-parse --verify "$ref^{commit}")
day=$(TZ=UTC git -C "$server" log -1 --format=%cd --date=format-local:'%Y-%m-%d %H:%M:%S UTC' "$sha")
names=$(git -C "$server" ls-tree --name-only "$sha" -- "${dirs[@]}" | grep '\.json$' | sed 's|.*/||; s/\.json$//' | sort -u || true)
[[ -n "$names" ]] || { echo "no contract snapshots under ${dirs[*]} at $sha" >&2; exit 1; }
out="$root/tools/server-tools.txt"
tmp=$(mktemp "$out.XXXXXX")
trap 'rm -f "$tmp"' EXIT
{
  echo "# Tool names defined by ac-mcp-server, one per line."
  echo "# Source: ac-mcp-server @ $sha ($day), file names under"
  echo "#   tests/mcp/contracts/dedicated/ and tests/mcp/contracts/projected/."
  echo "# This is what the server can register. A given client may list fewer"
  echo "# (exposure policy, cached tool lists), so skills still say \"if listed\"."
  echo "# Refresh: scripts/refresh-tool-snapshot.sh <path-to-ac-mcp-server> [ref]"
  printf '%s\n' "$names"
} > "$tmp"
mv "$tmp" "$out"
echo "wrote tools/server-tools.txt ($(grep -vc '^#' "$out") tools, $sha)"

# Exposure: the server's own dry run for the public caller, under production's switches.
export_dir=$(mktemp -d)
trap 'rm -f "$tmp"; rm -rf "$export_dir"' EXIT
git -C "$server" archive "$sha" | tar -x -C "$export_dir"
rows="$export_dir/exposure.tsv"
(cd "$export_dir" && uv run --quiet --frozen --no-dev python -m scripts.cli exposure dry-run \
  --env-file "$root/tools/production-switches.env" --format tsv) > "$rows"
# Tool-search tools are callable but never in tools/list, so they are exposed, not listed.
held=$(grep -v '^#' "$root/tools/openai-held.txt" | sed '/^$/d' | sort -u)
listed=$(awk -F'\t' '$1=="external" && $5=="allow" && $6=="listed" && $3!="tool_search" {print $2}' "$rows" | sort -u)
unlisted=$(awk -F'\t' '$1=="external" && $5=="allow" && $3=="tool_search" {print $2}' "$rows" | sort -u)
stale=$(comm -23 <(printf '%s\n' "$held") <(printf '%s\n' "$listed"))
[[ -z "$stale" ]] || { echo "tools/openai-held.txt names tools production does not list:" >&2; printf '  %s\n' $stale >&2; exit 1; }
n_listed=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
n_unlisted=$(printf '%s\n' "$unlisted" | sed '/^$/d' | wc -l | tr -d ' ')
n_held=$(printf '%s\n' "$held" | wc -l | tr -d ' ')
out="$root/tools/exposed-tools.txt"
tmp=$(mktemp "$out.XXXXXX")
{
  echo "# Tools production exposes, one per line, from ac-mcp-server's exposure policy."
  echo "# Source: ac-mcp-server @ $sha ($day), \`exposure dry-run\` for the public"
  echo "#   caller under tools/production-switches.env."
  echo "# $((n_listed + n_unlisted)) names: $n_listed listed and $n_unlisted callable but never listed. A name"
  echo "# marked \"held\" is held in OpenAI review: ChatGPT lacks it ($((n_listed - n_held)) listed there)."
  echo "# Refresh: scripts/refresh-tool-snapshot.sh <path-to-ac-mcp-server> [ref]"
  { printf '%s\n' "$listed" "$unlisted"; } | sort -u | sed '/^$/d' |
    awk -F'\t' 'NR==FNR {h[$0]=1; next} {print ($1 in h) ? $1 "\theld" : $1}' <(printf '%s\n' "$held") -
} > "$tmp"
mv "$tmp" "$out"
echo "wrote tools/exposed-tools.txt ($n_listed listed, $n_unlisted unlisted, $n_held held, $sha)"

# Annotations of the exposed tools that have no contract snapshot (the tool-search tools and get_profile), read from
# the server's own registration code: the same ToolAnnotations a client reads in tools/list.
annotations_file="$export_dir/annotations.json"
(cd "$export_dir" && uv run --quiet --frozen --no-dev python - <<'PY'
import asyncio, json
from fastmcp import FastMCP
from pydantic import SecretStr
from app.profile.settings import ProfileEnabled
from app.profile.tool import register_profile_tool
from app.public_catalog.tool_search import register_tool_search

mcp = FastMCP("annotations")
register_tool_search(mcp)
register_profile_tool(mcp, ProfileEnabled(id_secret=SecretStr("x" * 32)))
found = {t.name: t.annotations.model_dump(mode="json", by_alias=True, exclude_none=True) for t in asyncio.run(mcp.list_tools()) if t.annotations}
print(json.dumps(found))
PY
) > "$annotations_file"

# Definitions the eval mock server lists: each listed tool's contract snapshot, as a client reads it in tools/list.
out="$root/tools/tool-definitions.json"
tmp=$(mktemp "$out.XXXXXX")
printf '%s\n' "$listed" | python3 -I -c '
import json, pathlib, re, sys
contracts, source, annotations_file = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
unlisted = sys.argv[4:]
keys = ("name", "title", "description", "inputSchema", "annotations")
tools, missing = [], []
for name in sys.stdin.read().split():
    for kind in ("dedicated", "projected", "catalog_with_projected_tools"):
        path = contracts / kind / f"{name}.json"
        if path.is_file():
            contract = json.loads(path.read_text())
            tool = {k: contract[k] for k in keys if contract.get(k) is not None}
            if "annotations" in tool:  # snapshots use Python names; tools/list uses camelCase
                tool["annotations"] = {re.sub(r"_(.)", lambda m: m[1].upper(), k): v for k, v in tool["annotations"].items()}
            tools.append(tool)
            break
    else:
        missing.append(name)
# Every exposed tool without a contract snapshot still states whether it only reads; one the server does not annotate fails the refresh.
registered = json.loads(annotations_file.read_text())
bare = sorted(set(missing) | {n for n in unlisted if not any((contracts / k / f"{n}.json").is_file() for k in ("dedicated", "projected", "catalog_with_projected_tools"))})
if unannotated := [n for n in bare if n not in registered]:
    sys.exit(f"exposed tools with no contract snapshot and no annotations in the server code: {unannotated}")
rows = ",\n".join(json.dumps(t, sort_keys=True, ensure_ascii=False, separators=(",", ":")) for t in tools)
head = {"source": source, "no_contract_snapshot": missing, "no_contract_annotations": {n: dict(sorted(registered[n].items())) for n in bare}}
print(json.dumps(head)[:-1] + ", \"tools\": [\n" + rows + "\n]}")
print(f"{len(tools)} definitions, no snapshot for: {missing or ['none']}, annotations from the server code for: {bare or ['none']}", file=sys.stderr)
' "$export_dir/tests/mcp/contracts" "ac-mcp-server @ $sha ($day), tests/mcp/contracts/{dedicated,projected,catalog_with_projected_tools}/" "$annotations_file" $unlisted > "$tmp"
mv "$tmp" "$out"
echo "wrote tools/tool-definitions.json ($sha)"

# Output schemas of the tools the eval fixtures answer for (evals/canned and the suite's mocks), so scripts/check-fixture-schemas.py runs offline.
out="$root/tools/output-schemas.json"
tmp=$(mktemp "$out.XXXXXX")
python3 -I -c '
import json, pathlib, sys, tomllib
contracts, root, source = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
names = {p.stem for p in (root / "evals" / "canned").glob("*.md")}
for row in tomllib.loads((root / "evals" / "suite.toml").read_text())["row"]:
    for case in [row, *row.get("case", [])]:
        names.update(case.get("mocks", {}))
schemas, missing = {}, []
for name in sorted(names):
    for kind in ("dedicated", "projected", "catalog_with_projected_tools"):
        path = contracts / kind / f"{name}.json"
        if path.is_file() and json.loads(path.read_text()).get("outputSchema"):
            schemas[name] = json.loads(path.read_text())["outputSchema"]
            break
    else:
        missing.append(name)
if missing:
    sys.exit(f"fixtures for tools with no output schema in the contract snapshots: {missing}")
rows = ",\n".join(json.dumps(n) + ":" + json.dumps(s, sort_keys=True, ensure_ascii=False, separators=(",", ":")) for n, s in schemas.items())
print(json.dumps({"source": source})[:-1] + ", \"schemas\": {\n" + rows + "\n}}")
' "$export_dir/tests/mcp/contracts" "$root" "ac-mcp-server @ $sha ($day), outputSchema of tests/mcp/contracts/{dedicated,projected,catalog_with_projected_tools}/" > "$tmp"
mv "$tmp" "$out"
echo "wrote tools/output-schemas.json ($sha)"
