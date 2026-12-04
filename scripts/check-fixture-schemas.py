#!/usr/bin/env python3
"""Fail unless every eval fixture (evals/canned/*.md and each `mocks` entry in evals/suite.toml) is valid JSON that
validates against its tool's outputSchema in tools/output-schemas.json. Needs the jsonschema package; run it through
scripts/check-fixture-schemas.sh. Reads nothing from the network."""

import json
import pathlib
import sys
import tomllib

from jsonschema.validators import validator_for

ROOT = pathlib.Path(__file__).resolve().parent.parent


def fixtures():
    for path in sorted((ROOT / "evals" / "canned").glob("*.md")):
        yield path.stem, path.read_text(), str(path.relative_to(ROOT))
    for row in tomllib.loads((ROOT / "evals" / "suite.toml").read_text())["row"]:
        for case in [row, *row.get("case", [])]:
            for tool, body in case.get("mocks", {}).items():
                yield tool, body, f"evals/suite.toml row {row['id']}"


def main():
    schemas = json.loads((ROOT / "tools" / "output-schemas.json").read_text())["schemas"]
    problems, count = [], 0
    for tool, body, where in fixtures():
        count += 1
        if tool not in schemas:
            problems.append(f"{where}: no output schema for {tool} in tools/output-schemas.json; run scripts/refresh-tool-snapshot.sh")
            continue
        try:
            instance = json.loads(body)
        except json.JSONDecodeError as e:
            problems.append(f"{where}: {tool} fixture is not JSON ({e})")
            continue
        validator = validator_for(schemas[tool])(schemas[tool])
        for error in sorted(validator.iter_errors(instance), key=lambda e: list(map(str, e.path))):
            at = "/".join(map(str, error.path)) or "(top level)"
            problems.append(f"{where}: {tool} at {at}: {error.message[:200]}")
    for line in problems:
        print(f"::error::{line}", file=sys.stderr)
    if problems:
        return 1
    print(f"ok: {count} fixtures match their tools' output schemas")
    return 0


if __name__ == "__main__":
    sys.exit(main())
