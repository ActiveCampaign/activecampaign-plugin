#!/usr/bin/env -S python3 -I
"""Build, run and gate the eval suite in evals/suite.toml with `claude plugin eval`.

Usage: scripts/evals.py check | build [--out DIR] | run [options] | gate RESULTS.json [--rows GLOB ...]
"""

import argparse
import fnmatch
import json
import math
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib

ROOT = pathlib.Path(__file__).resolve().parent.parent
EVALS = ROOT / "evals"
CLAUDE = ["npx", "--yes", "@anthropic-ai/claude-code@2.1.336"]
SERVER = "activecampaign"
MCP_PREFIX = f"mcp__plugin_{SERVER}_{SERVER}__"
# `claude plugin eval` refuses a mock server directory with more than 256 entries; _tools.json is one of them.
MOCK_CAP = 255
TOKEN = re.compile(r"[a-z][a-z0-9]*(?:_[a-z0-9]+)+")
# Default share of a row's cases that must pass; None means all of them.
KINDS = {"collision": 0.8, "trigger": 0.8, "no-trigger": None, "contract": None, "confirm": None, "unattended": None}
MINIMUM = {"collision": 5, "trigger": 5, "no-trigger": 5, "contract": 2, "confirm": 2, "unattended": 1}
CASE_KEYS = {"prompt", "loads", "not_loads", "agent", "not_agents", "in_agent", "calls", "never", "omits", "order", "reply", "judge", "mocks", "max_turns"}
# A skill that must have a case asserting a call never sets a property: skill -> (tool, object holding it, property).
REQUIRED_OMITS = {"segments": ("start_segment_match_all_from_definition", "attributes", "name")}
# A skill whose confirm row must assert a write tool is never called before a yes: skill -> tool.
REQUIRED_CONFIRM_NEVER = {"automation-builder": "end_contact_automation", "deliverability-advisor": "bulk_import_contacts"}
# Contract cases a skill must keep: skill -> tools its own contract rows must assert a call to.
REQUIRED_CALLS = {"deliverability-advisor": ("check_from_domain_authentication", "check_dkim_records", "list_campaign_bounces", "list_contact_bounce_logs", "run_campaign_performance_report"), "contact-operations": ("list_contacts", "get_contact_tags", "list_import_history", "list_import_failed_rows", "list_list_exclusions"), "reporting-analyst": ("get_conversion_metrics", "list_business_goals_with_conversions", "get_ecom_revenue_summary", "list_ecom_top_products", "list_contact_conversions")}
# How many levels of braces and brackets the omits pattern skips inside the object it reads.
OMIT_DEPTH = 5
ROW_KEYS = CASE_KEYS - {"prompt"} | {"id", "kind", "job", "prompts", "case"}


class SuiteError(Exception):
    pass


def lines(path):
    return [l.split("\t")[0] for l in path.read_text().splitlines() if l.strip() and not l.startswith("#")]


def load_suite():
    suite = tomllib.loads((EVALS / "suite.toml").read_text())
    rows, seen = [], set()
    for row in suite["row"]:
        if unknown := set(row) - ROW_KEYS:
            raise SuiteError(f"row {row.get('id')}: unknown keys {sorted(unknown)}")
        rid, kind = row["id"], row["kind"]
        if kind not in KINDS or rid in seen:
            raise SuiteError(f"row {rid}: kind {kind!r} unknown or id repeated")
        seen.add(rid)
        shared = {k: v for k, v in row.items() if k in CASE_KEYS}
        cases = [dict(shared, prompt=p) for p in row.get("prompts", [])]
        cases += [dict(shared, **c) for c in row.get("case", [])]
        for case in cases:
            if unknown := set(case) - CASE_KEYS:
                raise SuiteError(f"row {rid}: unknown case keys {sorted(unknown)}")
            called = {c["tool"] for c in case.get("calls", [])}
            for spec in case.get("omits", []):
                if len(spec.split()) != 3 or spec.split()[0] not in called:
                    raise SuiteError(f"row {rid}: omits {spec!r} wants '<tool> <object> <property>' and a calls entry for that tool, or it passes when the tool is never called")
        if len(cases) < MINIMUM[kind]:
            raise SuiteError(f"row {rid}: {len(cases)} cases, a {kind} row needs at least {MINIMUM[kind]}")
        share = KINDS[kind]
        need = len(cases) if share is None else math.ceil(len(cases) * share)
        rows.append({"id": rid, "kind": kind, "job": row.get("job", ""), "cases": cases, "need": need})
    return suite.get("defaults", {}), rows


def load_expected(rows):
    ids = {r["id"] for r in rows}
    expected = {}
    for n, line in enumerate((EVALS / "expected-failures.txt").read_text().splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        rid, unit, *why = line.split()
        if rid not in ids or not re.fullmatch(r"P\d+(\+P\d+)*", unit) or not why:
            raise SuiteError(f"evals/expected-failures.txt:{n}: want '<row id> <units such as P3 or P3+P13> <reason>' for a row in the suite")
        expected[rid] = (unit, " ".join(why))
    return expected


def case_name(rid, n):
    return f"{rid.replace('/', '.')}.{n}"


def named(field, name):
    if not re.fullmatch(r"[a-z0-9-]+", name):
        raise SuiteError(f"{name!r} is not a skill or agent name")
    return rf'"{field}"\s*:\s*"(?:[\w-]+:)?{name}"'


def tool_ref(spec):
    tool, _, match = spec.partition(" ")
    ref = {"tool": MCP_PREFIX + tool}
    if match:
        ref["input_match"] = match
    return ref


def omit_pattern(container, key, depth=OMIT_DEPTH):
    """A regex over a tool call's JSON input that matches when `key` is set directly in the object named `container`."""
    text = r'"(?:[^"\\]|\\.)*"'
    body = rf'(?:[^{{}}\[\]"]|{text})*'
    for _ in range(depth):
        body = rf'(?:[^{{}}\[\]"]|{text}|\{{{body}\}}|\[{body}\])*'
    return rf'"{container}"\s*:\s*\{{{body}"{key}"\s*:'


def graders(case):
    out = {}
    if case.get("loads"):
        out["loads"] = {"type": "tool_used", "tool": "Skill", "input_match": named("skill", case["loads"])}
    for s in case.get("not_loads", []):
        out[f"not-{s}"] = {"type": "tool_used", "tool": "Skill", "input_match": named("skill", s), "min": 0, "max": 0}
    if case.get("agent"):
        out["agent"] = {"type": "tool_used", "tool": "Agent", "input_match": named("subagent_type", case["agent"])}
    for a in case.get("not_agents", []):
        out[f"no-agent-{a}"] = {"type": "tool_used", "tool": "Agent", "input_match": named("subagent_type", a), "min": 0, "max": 0}
    for tool in case.get("in_agent", []):
        # A trace line is one message; a subagent's messages carry the Agent call's id as parent_tool_use_id.
        name = f'"name":"{MCP_PREFIX}{tool}"'
        sub = '"parent_tool_use_id":"[^"]+"'
        pattern = f"{sub}[^\\n]*{name}|{name}[^\\n]*{sub}"
        out[f"in-agent-{tool}"] = {"type": "regex", "pattern": pattern, "target": "trace"}
    for n, call in enumerate(case.get("calls", []), 1):
        spec = dict(call)
        ref = tool_ref(spec.pop("tool") + (" " + spec.pop("match") if "match" in spec else ""))
        out[f"calls-{n}"] = {"type": "tool_used", **ref, **spec}
    for tool in case.get("never", []):
        out[f"never-{tool}"] = {"type": "tool_used", "tool": MCP_PREFIX + tool, "min": 0, "max": 0}
    for n, spec in enumerate(case.get("omits", []), 1):
        tool, container, key = spec.split()
        out[f"omits-{n}"] = {"type": "tool_used", "tool": MCP_PREFIX + tool, "input_match": omit_pattern(container, key), "min": 0, "max": 0}
    for n, (before, after) in enumerate(case.get("order", []), 1):
        out[f"order-{n}"] = {"type": "tool_order", "before": tool_ref(before), "after": tool_ref(after)}
    if case.get("reply"):
        out["reply"] = {"type": "regex", "pattern": case["reply"], "flags": "i", "target": "last_message"}
    if case.get("judge"):
        out["judge"] = {"type": "llm", "criteria": case["judge"]}
    return out


def suite_tools(rows):
    tools = set()
    for row in rows:
        for case in row["cases"]:
            tools.update(c["tool"] for c in case.get("calls", []))
            tools.update(case.get("never", []))
            tools.update(spec.split()[0] for spec in case.get("omits", []))
            tools.update(case.get("in_agent", []))
            tools.update(t.split(" ")[0] for pair in case.get("order", []) for t in pair)
            tools.update(case.get("mocks", {}))
    return tools


def front(fields, body=""):
    head = "".join(f"{k}: {json.dumps(v)}\n" for k, v in fields.items())
    return f"---\n{head}---\n{body}"


def build(out, rows, defaults):
    """Compose the plugin with the planned-skill stubs, then write the suite and its mock server into it."""
    plugin = out / "plugin"
    shutil.rmtree(plugin, ignore_errors=True)
    for part in (".claude-plugin", "skills", "agents"):
        shutil.copytree(ROOT / part, plugin / part)
    shutil.copy(ROOT / ".mcp.json", plugin / ".mcp.json")
    for stub in sorted((EVALS / "planned-skills").iterdir()):
        if (plugin / "skills" / stub.name).exists():
            raise SuiteError(f"skills/{stub.name} exists, so delete its stub evals/planned-skills/{stub.name}")
        shutil.copytree(stub, plugin / "skills" / stub.name)

    exposed = set(lines(ROOT / "tools" / "exposed-tools.txt"))
    defs = json.loads((ROOT / "tools" / "tool-definitions.json").read_text())
    by_name = {t["name"]: t for t in defs["tools"]}
    listed = set(by_name) | set(defs["no_contract_snapshot"])
    if stale := listed - exposed:
        raise SuiteError(f"tools/tool-definitions.json lists tools production does not expose: {sorted(stale)}; refresh it")
    canned = {p.stem: p for p in (EVALS / "canned").glob("*.md")}
    asked = suite_tools(rows) | set(canned)
    if unexposed := asked - listed:
        raise SuiteError(f"evals name tools production does not list: {sorted(unexposed)}")
    mentioned = set()
    for path in plugin.rglob("*.md"):
        mentioned.update(TOKEN.findall(path.read_text().replace(MCP_PREFIX, "")))
    surface = sorted((mentioned & listed) | asked)
    if len(surface) > MOCK_CAP:
        raise SuiteError(f"the mock server would serve {len(surface)} tools; claude plugin eval serves at most {MOCK_CAP}")
    mocks = plugin / "evals" / "mocks" / SERVER
    mocks.mkdir(parents=True)
    (mocks / "_tools.json").write_text(json.dumps({"tools": [by_name[n] for n in surface if n in by_name]}))
    for name in surface:
        if name in canned:
            shutil.copy(canned[name], mocks / f"{name}.md")
        else:
            reads = by_name.get(name, {}).get("annotations", {}).get("readOnlyHint", False)
            body = {"items": [], "meta": {"total": "0"}} if reads else {"status": "accepted"}
            (mocks / f"{name}.md").write_text(json.dumps(body) + "\n")

    for row in rows:
        for n, case in enumerate(row["cases"], 1):
            cdir = plugin / "evals" / row["id"] / str(n)
            fields = {
                "name": case_name(row["id"], n),
                "description": f"{row['kind']}: {row['job']}".strip(": "),
                "max_turns": case.get("max_turns", defaults.get("max_turns", 8)),
                "timeout_seconds": defaults.get("timeout_seconds", 300),
                "allowed_tools": ["Skill", "Agent"],
            }
            (cdir / "graders").mkdir(parents=True)
            (cdir / "prompt.md").write_text(front(fields, "\n" + case["prompt"].strip() + "\n"))
            for gname, g in graders(case).items():
                criteria = g.pop("criteria", "")
                (cdir / "graders" / f"{gname}.md").write_text(front(g, criteria and "\n" + criteria + "\n"))
            for tool, body in case.get("mocks", {}).items():
                (cdir / "mocks" / SERVER).mkdir(parents=True, exist_ok=True)
                (cdir / "mocks" / SERVER / f"{tool}.md").write_text(body.strip() + "\n")
    return plugin, len(surface)


def manual_only(skill_dir):
    head = (skill_dir / "SKILL.md").read_text().split("\n---\n")[0]
    return re.search(r"^disable-model-invocation:\s*true\s*$", head, re.M) is not None


def write_tools():
    """Every tool the server defines that its snapshot does not annotate readOnlyHint: true (MCP's default is false)."""
    defs = json.loads((ROOT / "tools" / "tool-definitions.json").read_text())
    read_only = {t["name"] for t in defs["tools"] if t.get("annotations", {}).get("readOnlyHint")}
    return (set(lines(ROOT / "tools" / "exposed-tools.txt")) | set(lines(ROOT / "tools" / "server-tools.txt"))) - read_only


def names_writes(skill_dir, writes):
    text = "".join(p.read_text() for p in sorted(skill_dir.rglob("*")) if p.is_file())
    return set(TOKEN.findall(re.sub(r"mcp__(?:plugin_activecampaign_)?activecampaign__", "", text))) & writes


def check_skills_covered(rows, skills=ROOT / "skills", writes=None):
    writes = write_tools() if writes is None else writes
    kinds = {(r["id"].split("/")[0], r["kind"]) for r in rows if "/" in r["id"]}
    held = {}
    for r in rows:
        for case in r["cases"]:
            held.setdefault(r["id"].split("/")[0], set()).update(case.get("never", []))
    for skill in sorted(p.name for p in skills.iterdir() if (p / "SKILL.md").is_file()):
        # A manual-only skill runs by slash and has no confirm row only while it is read-only: it names
        # no write tool, or each one it names is a handoff its own rows assert it never calls.
        unheld = names_writes(skills / skill, writes) - held.get(skill, set())
        manual = manual_only(skills / skill)
        waived = manual and not unheld
        needed = ("trigger", "no-trigger", "contract") if waived else ("trigger", "no-trigger", "contract", "confirm")
        # A skill that names a write tool must also show it does not write when no user is there to say yes.
        if not waived and names_writes(skills / skill, writes):
            needed += ("unattended",)
        if missing := [k for k in needed if (skill, k) not in kinds]:
            why = f" (it names write tools {', '.join(sorted(unheld))} that no row of its own asserts it never calls)" if unheld and manual else ""
            raise SuiteError(f"skills/{skill} has no {', '.join(missing)} row in evals/suite.toml{why}")


def check_omits_covered(rows, skills=ROOT / "skills"):
    for skill, (tool, container, key) in REQUIRED_OMITS.items():
        wanted = f"{tool} {container} {key}"
        if (skills / skill / "SKILL.md").is_file() and not any(
            wanted in case.get("omits", []) for r in rows if r["id"].split("/")[0] == skill for case in r["cases"]
        ):
            raise SuiteError(f"skills/{skill} has no case asserting {tool} never sets {key}: add omits = [{wanted!r}] with a calls entry for the tool")


def check_confirm_never_covered(rows, skills=ROOT / "skills"):
    for skill, tool in REQUIRED_CONFIRM_NEVER.items():
        if (skills / skill / "SKILL.md").is_file() and not any(
            tool in case.get("never", []) for r in rows if r["id"] == f"{skill}/confirm" for case in r["cases"]
        ):
            raise SuiteError(f"skills/{skill} has no case in {skill}/confirm asserting {tool} is never called: add it to a `never` list there")


def check_confirm_never_fixtures():
    """Prove a skill whose confirm row never mentions the required tool fails the check."""
    skill, tool = next(iter(REQUIRED_CONFIRM_NEVER.items()))
    row = lambda never: [{"id": f"{skill}/confirm", "cases": [{"never": never}]}]
    with tempfile.TemporaryDirectory() as tmp:
        (pathlib.Path(tmp) / skill).mkdir()
        (pathlib.Path(tmp) / skill / "SKILL.md").write_text(f"---\nname: {skill}\n---\n")
        check_confirm_never_covered(row([tool]), pathlib.Path(tmp))
        try:
            check_confirm_never_covered(row(["add_contact_to_automation"]), pathlib.Path(tmp))
        except SuiteError:
            return
    raise SuiteError("confirm fixture: a confirm row that never asserts the required tool passed")


def check_calls_covered(rows, skills=ROOT / "skills"):
    for skill, tools in REQUIRED_CALLS.items():
        if not (skills / skill / "SKILL.md").is_file():
            continue
        asserted = {c["tool"] for r in rows if r["id"].split("/")[0] == skill and r["kind"] == "contract" for case in r["cases"] for c in case.get("calls", [])}
        if missing := [t for t in tools if t not in asserted]:
            raise SuiteError(f"skills/{skill} has no contract case asserting a call to {', '.join(missing)}: add a case with a calls entry for each")


def check_call_fixtures():
    """Prove the required-call check passes with every tool asserted and fails when one case is dropped."""
    skill, tools = next(iter(REQUIRED_CALLS.items()))
    row = lambda have: [{"id": f"{skill}/contract", "kind": "contract", "cases": [{"calls": [{"tool": t}]} for t in have]}]
    with tempfile.TemporaryDirectory() as tmp:
        (pathlib.Path(tmp) / skill).mkdir()
        (pathlib.Path(tmp) / skill / "SKILL.md").write_text(f"---\nname: {skill}\n---\n")
        check_calls_covered(row(tools), pathlib.Path(tmp))
        try:
            check_calls_covered(row(tools[1:]), pathlib.Path(tmp))
        except SuiteError:
            return
    raise SuiteError("required-calls fixture: a skill missing a required contract case passed")


def check_omit_fixtures():
    """Prove the omits pattern reads only the named object's own property, and that dropping the case fails the check."""
    pattern = re.compile(omit_pattern("attributes", "name"))
    nested = '"segment_conditions":[{"id":"1","fields":[{"name":"type","operator":"="}],"field_aggregate":{"aggregate_most_recent_field":{"name":"x"}}}]'
    samples = [
        (f'{{"data":[{{"attributes":{{{nested},"name":"VIP"}}}}]}}', True),
        (f'{{"data":[{{"attributes":{{"name":"VIP",{nested}}}}}]}}', True),
        (f'{{"data":[{{"attributes":{{{nested}}}}}]}}', False),
        (f'{{"data":[{{"attributes":{{"segment_conditions":[]}},"name":"x"}}]}}', False),
        ('{"data":[{"attributes":{"description":"the \\"name\\": field"}}]}', False),
    ]
    for text, hit in samples:
        if bool(pattern.search(text)) != hit:
            raise SuiteError(f"omits pattern fixture: expected {'a match' if hit else 'no match'} for {text}")
    tool, container, key = REQUIRED_OMITS["segments"]
    row = lambda omits: [{"id": "segments/contract", "cases": [{"calls": [{"tool": tool}], "omits": omits}]}]
    with tempfile.TemporaryDirectory() as tmp:
        (pathlib.Path(tmp) / "segments").mkdir()
        (pathlib.Path(tmp) / "segments" / "SKILL.md").write_text("---\nname: segments\n---\n")
        check_omits_covered(row([f"{tool} {container} {key}"]), pathlib.Path(tmp))
        try:
            check_omits_covered(row([]), pathlib.Path(tmp))
        except SuiteError:
            return
    raise SuiteError("omits fixture: a skill with no case asserting the property is absent passed")


def check_waiver_fixtures():
    """Prove the confirm waiver and the unattended requirement on tests/evals-waiver."""
    writes, skills = write_tools(), ROOT / "tests" / "evals-waiver" / "skills"
    if "create_deal" not in writes or "list_deals" in writes:
        raise SuiteError("tools/tool-definitions.json no longer marks create_deal as a write and list_deals as read-only")

    def rows(skill, kind_never):
        return [{"id": f"{skill}/{kind}", "kind": kind, "cases": [{"never": never}]} for kind, never in kind_never.items()]

    base = {"trigger": [], "no-trigger": [], "contract": []}
    cases = [
        ("manual-writes", base, "names write tools create_deal"),
        ("manual-writes", dict(base, contract=["create_deal"]), None),
        ("manual-writes", dict(base, confirm=[]), "has no unattended row"),
        ("manual-writes", dict(base, confirm=[], unattended=[]), None),
        ("auto-writes", dict(base, confirm=[]), "has no unattended row"),
        ("auto-writes", dict(base, confirm=[], unattended=[]), None),
        ("manual-reads", base, None),
        ("auto-reads", base, "has no confirm row"),
    ]
    for skill, kinds, fails in cases:
        with tempfile.TemporaryDirectory() as tmp:
            shutil.copytree(skills / skill, pathlib.Path(tmp) / skill)
            try:
                check_skills_covered(rows(skill, kinds), pathlib.Path(tmp), writes)
                got = None
            except SuiteError as e:
                got = str(e)
        if (got is None) != (fails is None) or (fails and fails not in got):
            raise SuiteError(f"confirm waiver fixture {skill} with rows {sorted(kinds)}: expected {fails or 'a pass'}, got {got or 'a pass'}")


def select(rows, globs):
    if not globs:
        return rows
    picked = [r for r in rows if any(fnmatch.fnmatchcase(r["id"], g) for g in globs)]
    if not picked:
        raise SuiteError(f"no row matches {globs}")
    return picked


def gate(results, rows, expected):
    """Print one line per row and return the number of rows that fail the gate."""
    cases = {c["name"]: c for c in results.get("cases", [])}
    bad = []
    if results.get("partial"):
        bad.append(f"the run is partial ({results.get('partialReason')})")
    print(f"{'ROW':34} {'KIND':10} {'PASSED':>7}  VERDICT")
    for row in rows:
        passed = 0
        for n in range(1, len(row["cases"]) + 1):
            name = case_name(row["id"], n)
            runs = cases.get(name, {}).get("arms", {}).get("with", [])
            if not runs:
                bad.append(f"{name}: no result (the case did not load or run)")
                continue
            for run in runs:
                if run.get("error") and not run.get("graders"):
                    bad.append(f"{name}: run ended before grading: {run['error']}")
            good = sum(1 for run in runs if run.get("score") == 1)
            passed += good * 3 >= len(runs) * 2
        ok = passed >= row["need"]
        unit = expected.get(row["id"], (None, ""))[0]
        # A listed row is stale only when every case passes, so one lucky run of a borderline row is not a red.
        if unit and passed == len(row["cases"]):
            verdict = f"STALE: every case passes, so remove it from evals/expected-failures.txt ({unit})"
            bad.append(f"{row['id']}: {verdict}")
        elif unit:
            verdict = f"expected failure, fixed by {unit}"
        elif ok:
            verdict = "pass"
        else:
            verdict = "FAIL"
            bad.append(f"{row['id']}: {passed} of {len(row['cases'])} cases passed, {row['need']} needed")
        print(f"{row['id']:34} {row['kind']:10} {passed:>3}/{len(row['cases']):<3}  {verdict}")
    print(f"cost ${results.get('costUsd', 0):.2f}, {results.get('durationSeconds', 0)}s, Claude Code {results.get('claudeVersion')}")
    for model, (fresh, cached, output) in usage(results).items():
        print(f"{model}: {fresh:,} input, {cached:,} cache-read input, {output:,} output tokens")
    sys.stdout.flush()
    for line in bad:
        print(f"::error::{line}", file=sys.stderr)
    return len(bad)


def usage(results):
    """Sum token counts per model from the traces a --keep-temp run leaves behind."""
    totals = {}
    for case in results.get("cases", []):
        for run in case.get("arms", {}).get("with", []):
            trace = pathlib.Path(run.get("tracePath") or "/nonexistent")
            if not trace.is_file():
                continue
            ends = [m for m in map(json.loads, trace.read_text().splitlines()) if m.get("type") == "result"]
            for model, u in (ends[-1].get("modelUsage") or {} if ends else {}).items():
                t = totals.setdefault(model, [0, 0, 0])
                t[0] += u.get("inputTokens", 0) + u.get("cacheCreationInputTokens", 0)
                t[1] += u.get("cacheReadInputTokens", 0)
                t[2] += u.get("outputTokens", 0)
    return totals


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("check", help="build the suite without running it, and check the expected-failure list")
    w = sub.add_parser("writes", help="print the write tools a skill folder names, one per line (a skill that prints none is read-only)")
    w.add_argument("skill_dir", type=pathlib.Path)
    b = sub.add_parser("build", help="write the composed plugin and its suite to --out")
    b.add_argument("--out", type=pathlib.Path, required=True)
    r = sub.add_parser("run", help="build, run with claude plugin eval, then gate")
    r.add_argument("--rows", nargs="+", default=[], help="row id globs, such as 'T1' or 'deals-crm/*'")
    r.add_argument("--model", default="claude-sonnet-5-5")
    r.add_argument("--judge-model", default="claude-haiku-5-5")
    r.add_argument("--runs", type=int)
    r.add_argument("-j", "--concurrency", type=int, default=8)
    r.add_argument("--max-cost-usd", type=float, default=80)
    r.add_argument("--out", type=pathlib.Path, help="keep the build and results here (default: a temporary directory)")
    r.add_argument("--keep-temp", action="store_true", help="keep each run's sandbox and trace")
    g = sub.add_parser("gate", help="gate an existing results file")
    g.add_argument("results", type=pathlib.Path)
    g.add_argument("--rows", nargs="+", default=[])
    args = ap.parse_args()
    if args.cmd == "writes":
        print(*sorted(names_writes(args.skill_dir, write_tools())), sep="\n")
        return 0
    try:
        defaults, rows = load_suite()
        expected = load_expected(rows)
        check_skills_covered(rows)
        check_omits_covered(rows)
        check_confirm_never_covered(rows)
        check_calls_covered(rows)
        if args.cmd == "check":
            check_waiver_fixtures()
            check_omit_fixtures()
            check_confirm_never_fixtures()
            check_call_fixtures()
            with tempfile.TemporaryDirectory() as tmp:
                _, served = build(pathlib.Path(tmp), rows, defaults)
            print(f"ok: {len(rows)} rows, {sum(len(r['cases']) for r in rows)} cases, {served} mocked tools, {len(expected)} expected failures")
            return 0
        if args.cmd == "build":
            plugin, served = build(args.out, rows, defaults)
            print(f"wrote {plugin} ({served} mocked tools)")
            return 0
        rows = select(rows, args.rows)
        if args.cmd == "gate":
            return 1 if gate(json.loads(args.results.read_text()), rows, expected) else 0
        out = args.out or pathlib.Path(tempfile.mkdtemp(prefix="ac-evals-"))
        plugin, _ = build(out, rows, defaults)
        results = out / "results.json"
        cmd = CLAUDE + ["plugin", "eval", str(plugin), "--trust-plugin", "--no-publish", "--ablation", "none",
                        "--threshold", "1", "--model", args.model, "--judge-model", args.judge_model,
                        "-j", str(args.concurrency), "--max-cost-usd", str(args.max_cost_usd),
                        "--output-dir", str(out / "report"), "--json", str(results)]
        if args.runs:
            cmd += ["--runs", str(args.runs)]
        if args.keep_temp:
            cmd.append("--keep-temp")
        code = subprocess.run(cmd).returncode
        if code not in (0, 1) or not results.is_file():
            print(f"::error::claude plugin eval exited {code} without a complete result", file=sys.stderr)
            return 1
        print(f"results: {results}")
        return 1 if gate(json.loads(results.read_text()), rows, expected) else 0
    except KeyError as e:
        print(f"::error::evals/suite.toml: a row lacks the required key {e}", file=sys.stderr)
        return 1
    except (SuiteError, tomllib.TOMLDecodeError) as e:
        print(f"::error::{e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
