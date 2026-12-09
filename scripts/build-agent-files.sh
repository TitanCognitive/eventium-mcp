#!/usr/bin/env bash
# Generates the per-client agent instruction files from one shared body.
#
# Three hand-maintained copies of the same guidance drift, and the copy that
# drifts is the one nobody reads until it is wrong. Regenerate instead:
#
#   ./scripts/build-agent-files.sh
#
# check-integrations.sh fails if a generated file is stale.
set -euo pipefail
cd "$(dirname "$0")/.."

BODY=_shared-agent-instructions.md
[ -f "$BODY" ] || { echo "missing $BODY" >&2; exit 1; }

GEN="<!-- GENERATED FROM _shared-agent-instructions.md BY scripts/build-agent-files.sh -- DO NOT EDIT -->"

{
  echo "# Eventium — project instructions for Claude Code"
  echo
  echo "$GEN"
  echo
  cat "$BODY"
} > claude-code/CLAUDE.md

{
  echo "---"
  echo "description: Eventium API and SDK conventions"
  echo "globs:"
  echo "alwaysApply: true"
  echo "---"
  echo
  echo "$GEN"
  echo
  cat "$BODY"
} > cursor/eventium.mdc

{
  echo "# Eventium — agent instructions"
  echo
  echo "$GEN"
  echo
  cat "$BODY"
} > codex/AGENTS.md

echo "regenerated:"
for f in claude-code/CLAUDE.md cursor/eventium.mdc codex/AGENTS.md; do
  echo "  $f ($(wc -l < "$f") lines)"
done
