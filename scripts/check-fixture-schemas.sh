#!/usr/bin/env bash
# Fail unless every eval fixture validates against its tool's output schema (tools/output-schemas.json).
# Installs jsonschema into a throwaway virtualenv. Usage: scripts/check-fixture-schemas.sh
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
venv=$(mktemp -d)
trap 'rm -rf "$venv"' EXIT
python3 -m venv "$venv"
"$venv/bin/pip" install --quiet --disable-pip-version-check jsonschema==4.23.0
"$venv/bin/python" -I "$root/scripts/check-fixture-schemas.py"
