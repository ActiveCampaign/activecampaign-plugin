#!/usr/bin/env bash
# Fail if a skill or agent names a tool production does not publish (tools/exposed-tools.txt).
# Usage: scripts/check-tool-refs.sh. A line saying "may be absent" excuses a defined but unpublished tool.
# The held run tools are named only inside the shared headless-run block, which opens by saying they are
# used only when the server lists them; a file that names one outside that block fails.
set -euo pipefail
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
marker='may be absent'
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
grep -v '^#' "$root/tools/exposed-tools.txt" | sed '/^$/d' > "$tmp/exposed"
grep -v '^#' "$root/tools/server-tools.txt" | sed '/^$/d' > "$tmp/server"
grep -v '^#' "$root/tools/not-tools.txt" | sed '/^$/d' > "$tmp/skip"
files=$(for d in skills agents; do if [[ -d "$root/$d" ]]; then find "$root/$d" -type f; fi; done | sort)
run_begin='<!-- BEGIN shared/headless-run.md'
run_end='<!-- END shared/headless-run.md -->'
[[ -n "$files" ]] || { echo "Found no files under skills or agents; the scan is broken." >&2; exit 2; }
# shellcheck disable=SC2086
awk -v marker="$marker" -v root="$root/" -v tmp="$tmp" -v rbegin="$run_begin" -v rend="$run_end" '
  BEGIN {
    while ((getline l < (tmp "/exposed")) > 0) { split(l, p, "\t"); known[p[1]] = 1; if (p[2] == "held") held[p[1]] = 1; else published[p[1]] = 1 }
    while ((getline l < (tmp "/server")) > 0) known[l] = 1
    while ((getline l < (tmp "/skip")) > 0) skip[l] = 1
  }
  FNR == 1 { inrun = 0 }
  index($0, rbegin) == 1 { inrun = 1 }
  index($0, rend) == 1 { inrun = 0 }
  {
    line = $0
    gsub(/mcp__(plugin_activecampaign_)?activecampaign__/, "", line)
    rest = line
    while (match(rest, /[A-Za-z0-9_]+/)) {
      tok = substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
      if (tok !~ /^([a-z][a-z0-9]*(_[a-z0-9]+)+|mcp__.*)$/ || tok in skip) continue
      seen[tok] = 1
      if (tok in published) continue
      if (!(tok in known)) why = "not defined by the server"
      else if (index($0, marker)) { marked[tok] = 1; continue }
      else if (inrun && tok in held) { marked[tok] = 1; continue }
      else if (tok in held) why = "held in OpenAI review, so ChatGPT lacks it"
      else why = "defined by the server but not exposed by production"
      path = substr(FILENAME, length(root) + 1)
      printf "  %s:%d  %s  (%s)\n", path, FNR, tok, why > "/dev/stderr"
      bad = 1
    }
  }
  END {
    n = 0; for (t in seen) n++
    m = 0; for (t in marked) m++
    if (n == 0) { print "Found no tool references under skills or agents; the scan is broken." > "/dev/stderr"; exit 2 }
    if (bad) exit 1
    printf "ok: %d tool references, all published by production (%d only on lines saying \"%s\")\n", n, m, marker
  }
' $files || {
  rc=$?
  [[ $rc -eq 1 ]] && echo "Fix the name, or say \"$marker\" on the line (see tools/exposed-tools.txt, tools/not-tools.txt, README Maintaining)." >&2
  exit $rc
}
