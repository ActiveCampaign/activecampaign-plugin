#!/usr/bin/env bash
# Fail if a skill, agent, or command names a tool the server doesn't define.
# Every snake_case word is treated as a tool name unless tools/not-tools.txt lists it.
# Checks names only; whether each claim about a tool is still true is a review job.
# Usage: scripts/check-tool-refs.sh   (reads tools/server-tools.txt)
set -euo pipefail
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
known=$(mktemp); skip=$(mktemp)
trap 'rm -f "$known" "$skip"' EXIT
grep -v '^#' "$root/tools/server-tools.txt" | sed '/^$/d' | sort -u > "$known"
grep -v '^#' "$root/tools/not-tools.txt" | sed '/^$/d' | sort -u > "$skip"
refs=$(
  grep -rh '' "$root/skills" "$root/agents" "$root/commands" \
    | sed -E 's/mcp__(plugin_activecampaign_)?activecampaign__//g' \
    | grep -oE '[A-Za-z0-9_]+' | grep -E '^([a-z][a-z0-9]*(_[a-z0-9]+)+|mcp__.*)$' | sort -u | comm -23 - "$skip" || true
)
missing=$(comm -23 <(printf '%s\n' "$refs" | sed '/^$/d') "$known")
count=$(printf '%s\n' "$refs" | sed '/^$/d' | wc -l | tr -d ' ')
if [[ $count -eq 0 ]]; then
  echo "Found no tool references under skills, agents, or commands; the scan is broken." >&2
  exit 1
fi
if [[ -n "$missing" ]]; then
  echo "Names not defined by the server (see tools/server-tools.txt; list non-tools in tools/not-tools.txt):" >&2
  printf '  %s\n' $missing >&2
  exit 1
fi
echo "ok: $count tool references, all defined by the server"
