#!/usr/bin/env bash
# Rebuild tools/server-tools.txt, tools/exposed-tools.txt and tools/tool-definitions.json from one commit of ac-mcp-server, read from git objects only.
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

# Definitions the eval mock server lists: each listed tool's contract snapshot, as a client reads it in tools/list.
out="$root/tools/tool-definitions.json"
tmp=$(mktemp "$out.XXXXXX")
printf '%s\n' "$listed" | python3 -I -c '
import json, pathlib, re, sys
contracts, source = pathlib.Path(sys.argv[1]), sys.argv[2]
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
rows = ",\n".join(json.dumps(t, sort_keys=True, ensure_ascii=False, separators=(",", ":")) for t in tools)
head = {"source": source, "no_contract_snapshot": missing}
print(json.dumps(head)[:-1] + ", \"tools\": [\n" + rows + "\n]}")
print(f"{len(tools)} definitions, no snapshot for: {missing or 'none'}", file=sys.stderr)
' "$export_dir/tests/mcp/contracts" "ac-mcp-server @ $sha ($day), tests/mcp/contracts/{dedicated,projected,catalog_with_projected_tools}/" > "$tmp"
mv "$tmp" "$out"
echo "wrote tools/tool-definitions.json ($sha)"
