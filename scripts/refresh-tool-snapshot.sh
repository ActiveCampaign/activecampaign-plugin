#!/usr/bin/env bash
# Rebuild tools/server-tools.txt from one commit of ac-mcp-server, read from git objects only.
# Usage: scripts/refresh-tool-snapshot.sh <path-to-ac-mcp-server> [ref]   (ref defaults to origin/main)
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
