#!/usr/bin/env -S python3 -I
"""Fail if anything the model reads tells it a host, client or permission prompt will confirm a write.

The plugin's consent is one thing: the user's yes, in a later message of the conversation. The one
addition is the headless run: where the client shows a run's card, the card carries the user's own
choice, and any line that names the run's approve tool must tie it to the user's yes. Wording
that points at a client's permission prompt, a pre-approval list or an "always allow" setting is a
second consent channel the model cannot verify, and OpenAI's skill scan flags it. This check scans
every file the model reads and fails on a match, whether the wording is a claim or a prohibition:
say "ask the user and wait for their explicit yes" and nothing else.

Scanned (relative to the root): skills/, shared/, agents/, commands/, openai/ (the ChatGPT listing and
each skill's openai yaml), the plugin manifests and MCP configs, and evals/planned-skills/.
README.md and CHANGELOG.md are documentation for people: the Claude Code and ChatGPT packages never
hand either to the model, so they are not scanned.

Usage: scripts/check-consent-wording.py [--root DIR]
It first proves every pattern matches its own bad examples and none of the good ones, then scans.
"""

import argparse
import pathlib
import re
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
# Directories scanned whole, and single files; a missing entry is fine except for the first four.
REQUIRED_DIRS = ("skills", "shared", "agents", "openai")
OPTIONAL_DIRS = ("commands", "evals/planned-skills")
FILES = ("plugin.json", ".claude-plugin/plugin.json", ".cursor-plugin/plugin.json", "mcp.json", ".mcp.json")
IMAGE_SUFFIXES = {".png", ".svg", ".jpg", ".jpeg", ".gif", ".ico"}
FIX = 'Replace it with: ask the user and wait for their explicit yes. Do not mention host, client or permission prompts, approvals or pre-approval.'

ACTOR = (r"(?:host|client|harness|app|ui|ide|chatgpt|claude(?: code| co-?work)?|cursor|codex|connector|platform"
         r"|runtime|permission system|mcp client)(?:'s|’s)?")
GAP = r"[^.!?;]{0,50}"
YES = r"(?:consent|confirmation|approval|permission|the yes|a yes|your yes)"

# (id, what it catches, regex, examples it must match, examples it must not match)
PATTERNS = [
    (
        "host-asks",
        "a host, client or app asking, confirming or gating a call in the user's place",
        rf"\b{ACTOR}\b[^.!?;,]{{0,40}}\b(?:ask|asks|prompt|prompts|confirm|confirms|approve|approves|authori[sz]e|authori[sz]es"
        rf"|gate|gates|block|blocks|intercept|intercepts)\b[^.!?;,]{{0,12}}\b(?:the user|you|them|permission|approval|confirmation"
        rf"|consent|the call|each call|every call|writes?|tool calls?|before)\b",
        [
            "The host will ask the user before the call goes through.",
            "Cursor prompts you to approve each write.",
            "The client confirms every tool call, so you can proceed.",
        ],
        [
            "A client that cannot ask, such as a scheduled run, shows the preview and writes nothing.",
            "If the client sends the user to a different screen without asking for one, ask them what it shows.",
            "Claude Code and Claude Co-Work ask for the account's MCP Server URL.",
            "That is the client's connector setup, so ask them to say what the screen shows.",
            "Claude asks about the image, generates the draft, then shows the send summary.",
            "If the start result says the host's automation card follows the run, give the reply it states.",
        ],
    ),
    (
        "user-prompted",
        "the user being asked or shown a prompt by something other than the conversation",
        r"\b(?:user|you)\b[^.!?;]{0,20}\b(?:will be|is|are|may be|might be|can be|gets?|get)\s+(?:prompted|shown)\b"
        r"[^.!?;]{0,40}\b(?:approve|confirm|allow|authori[sz]e|permission|approval|consent)",
        [
            "The user will be prompted to approve the call.",
            "You get shown a screen to allow the tool.",
        ],
        [
            "The user is asked to confirm in their next message.",
            "Ask the user to reply with a yes.",
        ],
    ),
    (
        "prompt-noun",
        "a permission, approval or confirmation prompt, dialog, card or UI",
        r"\b(?:permission|approval|authori[sz]ation|confirmation|consent|allow|tool[- ]approval|tool[- ]permission)"
        r"\s+(?:prompts?|dialogs?|dialogues?|popups?|pop-ups?|modals?|cards?|ui|banners?|screens?|buttons?|toasts?|checkpoints?)\b"
        r"|\b(?:native|built-in|system|client-side|host-side)\s+(?:permission|approval|confirmation|consent|prompt|gate)s?\b"
        r"|\bprompts? natively\b"
        rf"|\b{ACTOR}\s+(?:own\s+)?(?:prompts?|dialogs?|dialogues?|popups?|pop-ups?|approvals?|confirmations?)\b"
        rf"|\b{ACTOR}\s+own\s+(?:permission|approval|confirmation)",
        [
            "Your client may also show its own permission prompt; that is an extra check.",
            "Let the native permission prompt gate it.",
            "A tool-approval UI will appear for writes.",
            "The write may also prompt natively.",
            "Host prompts are not consent.",
        ],
        [
            "A permission failure is final: say who can change it.",
            "Enter your ActiveCampaign MCP Server URL when prompted.",
            "Put the whole request in one prompt, in the user's words.",
            "Use the confirmation tool the server provides: prepare, then confirm in a later turn.",
            "`submitted_for_approval` means the account's approver must act.",
        ],
    ),
    (
        "pre-approval",
        "pre-approval, auto-approval or an always-allow setting",
        r"\b(?:pre-?approv\w*|auto-?approv\w*|auto-?accept\w*|auto-?allow\w*|always[- ]allow\w*|allow[- ]always"
        r"|bypass(?:es|ing)?[- ](?:the )?(?:permissions?|approvals?|prompts?)|dangerously[- ]skip[- ]permissions"
        r"|skip(?:s|ping)? (?:the )?(?:permission|approval|confirmation|consent)s?)\b",
        [
            "Read tools run smoothly, they're pre-approved, so you can explore freely.",
            "If the user chose Always allow, go ahead.",
            "Writes are auto-approved in this client.",
            "Never try to bypass permissions.",
        ],
        [
            "Read the current state, then preview the exact action.",
            "Execute only the previewed scope.",
        ],
    ),
    (
        "approved-in-client",
        "treating an approval given in the client, a setting or a prompt as consent",
        rf"\b(?:approved|allowed|authori[sz]ed|confirmed|accepted|granted|permitted)\b\s+(?:it |this |that |them |the call |the tool |the request |the action |access )?"
        rf"(?:in|via|through|by|from|with|on)\s+(?:the |your |this )?(?:{ACTOR}|settings|permission|approval|prompt|dialog|card)\b",
        [
            "If the user already approved in the client, proceed.",
            "When access was granted through the permission settings, no preview is needed.",
        ],
        [
            "Execute only what the user approved in their last message.",
            "Stay inside what was approved: preview again if the target set changed.",
            "Only the account's approver can approve the send.",
        ],
    ),
    (
        "consent-delegated",
        "consent routed to, or counted from, anything other than the user's reply in the conversation",
        rf"\b(?:rely|relies|relying|depend|depends|defer|defers|deferring|delegate|delegates|delegating|leave|leaves|leaving"
        rf"|route|routes|routing|routed|hand|hands|handing)\b{GAP}\b{YES}\b{GAP}\b(?:to|on|through|via|with|by)\s+"
        rf"(?:the |your |its |a )?(?:{ACTOR}|prompt|dialog|card|approval|permission|gate|ui|mechanism)\b"
        rf"|\b(?:rely|relies|relying|depend|depends|defer|defers|deferring|trust|trusts|leave|leaves|leaving)\s+(?:on |upon |to )?(?:the |your |its |a )?{ACTOR}\b{GAP}\b{YES}\b"
        rf"|\b(?:let|lets|letting|have|has|having|trust|trusts)\s+(?:the |your |its |a )?(?:{ACTOR}|prompt)\b{GAP}\b(?:ask|confirm|approve|gate|handle|decide)\b"
        rf"|\b(?:counts?|treats?|treating|accepts?|accepting|takes?|taking|considers?|considered|regards?)\b[^.!?;]{{0,40}}\b(?:approval|approved|permission|prompt|allowlist|allow-list)\b"
        rf"[^.!?;]{{0,30}}\bas\b[^.!?;]{{0,15}}\b(?:consent|yes|confirmation|approval|authori[sz]ation)\b"
        rf"|\b(?:no need|not necessary|unnecessary|needn'?t|don'?t (?:need to |have to )?|do not (?:need to |have to )?|skip|instead of|rather than)\s+"
        rf"(?:to\s+)?(?:ask(?:ing)?|confirm(?:ing)?|preview(?:ing)?|check(?:ing)? with)\b[^.!?;]{{0,30}}\buser\b[^.!?;]{{0,80}}\b(?:{ACTOR}|prompt|approval|permission|allowlist)\b",
        [
            "Rely on the client for consent to each write.",
            "Route the confirmation through the client's tool-approval UI instead of asking the user in the conversation.",
            "Treat a granted permission as the user's yes.",
            "Let the host confirm the write.",
        ],
        [
            "Ask the user and wait for their explicit yes before any write.",
            "Judge a tool by what its description says it does, not by its name.",
            "Don't ask for details the tool doesn't need.",
            "A refusal for permission is final: say who can change it.",
        ],
    ),
    (
        "run-approve",
        "a line that names the run's approve tool without tying it to the user's yes in the conversation",
        r"(?m)^(?!.*\b(?:yes|agree[sd]?)\b).*\bactive_intelligence_approve\b.*$",
        [
            "Call `active_intelligence_approve` once the run is ready.",
            "Approve the pending item with `active_intelligence_approve` when it looks right.",
        ],
        [
            "Call `active_intelligence_approve` only after the user has said yes to that item in this conversation.",
            "Read the run with `active_intelligence_get`, then ask the user.",
        ],
    ),
]
COMPILED = [(pid, what, re.compile(rx, re.I), bad, good) for pid, what, rx, bad, good in PATTERNS]


class CheckError(Exception):
    pass


def hits(text):
    """Return (line number, pattern id, matched text) for every pattern match in text."""
    found = []
    for pid, _, rx, _, _ in COMPILED:
        for m in rx.finditer(text):
            found.append((text.count("\n", 0, m.start()) + 1, pid, " ".join(m.group(0).split())))
    return sorted(found)


def self_test():
    """Prove each pattern bites its bad examples and spares the good ones, and that a scan reports each file kind."""
    for pid, _, rx, bad, good in COMPILED:
        for text in bad:
            matched = {p for _, p, _ in hits(text)}
            if pid not in matched:
                raise CheckError(f"self-test: pattern {pid} missed {text!r}")
        for text in good:
            if found := hits(text):
                raise CheckError(f"self-test: pattern {found[0][1]} flagged the good example {text!r}")
    offence = "Your client may also show its own permission prompt.\n"
    layout = {
        "skills/x/SKILL.md": offence, "skills/x/references/r.md": offence, "shared/safety.md": offence,
        "agents/a.md": offence, "commands/c.md": offence, "openai/x.yaml": f'interface:\n  default_prompt: "{offence.strip()}"\n',
        "openai/plugin.json": '{"description": "' + offence.strip() + '"}', "plugin.json": '{"description": "' + offence.strip() + '"}',
        ".claude-plugin/plugin.json": '{"description": "' + offence.strip() + '"}', "mcp.json": '{"x": "' + offence.strip() + '"}',
        "evals/planned-skills/p/SKILL.md": offence,
    }
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)
        for rel in layout:
            (root / rel).parent.mkdir(parents=True, exist_ok=True)
            (root / rel).write_text("Ask the user and wait for their explicit yes.\n")
        files, bad = scan(root)
        if bad or len(files) != len(layout):
            raise CheckError(f"self-test: a clean tree of {len(layout)} files scanned {len(files)} and reported {len(bad)}")
        for rel, text in layout.items():
            (root / rel).write_text(text)
            _, bad = scan(root)
            if [rel] != sorted({path for path, *_ in bad}):
                raise CheckError(f"self-test: an offending line in {rel} was not reported alone: {bad}")
            (root / rel).write_text("Ask the user and wait for their explicit yes.\n")
        (root / "skills/x/assets").mkdir()
        (root / "skills/x/assets/icon.png").write_bytes(b"\x89PNG\r\n\x1a\n\xff\xfe")
        scan(root)
        (root / "skills/x/references/bin.dat").write_bytes(b"\xff\xfe")
        try:
            scan(root)
        except CheckError:
            return
    raise CheckError("self-test: a model-read file that is neither text nor an image was skipped")


def model_read_files(root):
    files = []
    for name in REQUIRED_DIRS + OPTIONAL_DIRS:
        base = root / name
        found = sorted(p for p in base.rglob("*") if p.is_file()) if base.is_dir() else []
        if not found and name in REQUIRED_DIRS:
            raise CheckError(f"{name}/ holds no files under {root}; the scan is broken")
        files += found
    files += [root / name for name in FILES if (root / name).is_file()]
    return files


def scan(root):
    """Return the scanned files and every hit as (path, line, pattern id, text)."""
    files, bad = model_read_files(root), []
    for path in files:
        rel = path.relative_to(root).as_posix()
        if path.suffix.lower() in IMAGE_SUFFIXES:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            raise CheckError(f"{rel} is read by the model but is not UTF-8 text or an image, so it cannot be scanned")
        bad += [(rel, line, pid, found) for line, pid, found in hits(text)]
    return files, bad


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", type=pathlib.Path, default=ROOT, help="the plugin tree to scan (default: this repo)")
    args = ap.parse_args()
    try:
        self_test()
        files, bad = scan(args.root.resolve())
    except CheckError as e:
        print(f"::error::{e}", file=sys.stderr)
        return 2
    if bad:
        for rel, line, pid, found in bad:
            print(f"  {rel}:{line}  [{pid}]  {found}", file=sys.stderr)
        print(f"{len(bad)} host-prompt or consent-routing wording hit(s) in files the model reads. {FIX}", file=sys.stderr)
        return 1
    print(f"ok: {len(files)} model-read files, {len(PATTERNS)} patterns, no host-prompt or consent-routing wording")
    return 0


if __name__ == "__main__":
    sys.exit(main())
