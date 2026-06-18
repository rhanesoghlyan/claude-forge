#!/usr/bin/env bash
#
# Stop-gate verification hook (plugin-hosted).
#
# Reads <repo>/.claude/verify.json, runs `typecheck` then `test`, and BLOCKS the
# turn from ending (exit 2, errors on stderr) if either fails so the model must
# self-correct. Guarded by `stop_hook_active`: if the stop is already the result
# of a previous Stop-hook block, we allow it so a persistently-red suite can't
# trap the model in an infinite "keep working" loop.
#
# This script lives in the plugin, OUTSIDE any repo, so it locates the target
# repo via CLAUDE_PROJECT_DIR (set by Claude Code at runtime). For standalone
# self-tests, pass the repo path as $1. If neither is available it fails loudly
# rather than guessing — a wrong guess would verify the wrong tree.
set -uo pipefail

PROJECT_DIR="${1:-${CLAUDE_PROJECT_DIR:-}}"
if [ -z "$PROJECT_DIR" ]; then
  echo "verify: CLAUDE_PROJECT_DIR is unset and no repo path was passed as \$1." >&2
  exit 2
fi
VERIFY_JSON="$PROJECT_DIR/.claude/verify.json"

# --- Read hook input (if any) and honor the infinite-loop guard ---------------
INPUT=""
if [ ! -t 0 ]; then INPUT="$(cat)"; fi

STOP_ACTIVE="$(printf '%s' "$INPUT" | node -e "
let s=''; try { s = require('fs').readFileSync(0, 'utf8'); } catch (e) {}
let v = false; try { v = !!JSON.parse(s).stop_hook_active; } catch (e) {}
process.stdout.write(v ? '1' : '0');
")"

if [ "$STOP_ACTIVE" = "1" ]; then
  echo "verify: stop_hook_active set — allowing stop to avoid an infinite loop." >&2
  exit 0
fi

if [ ! -f "$VERIFY_JSON" ]; then
  echo "verify: missing $VERIFY_JSON" >&2
  exit 2
fi

read_cmd() {
  node -e "const c = require('$VERIFY_JSON'); process.stdout.write(c['$1'] || '');"
}

TYPECHECK_CMD="$(read_cmd typecheck)"
TEST_CMD="$(read_cmd test)"

cd "$PROJECT_DIR" || { echo "verify: cannot cd to $PROJECT_DIR" >&2; exit 2; }

failed=0
report=""

run_step() {
  local name="$1" cmd="$2" out
  [ -z "$cmd" ] && return 0
  echo "verify: ▶ $name → $cmd" >&2
  if out="$(eval "$cmd" 2>&1)"; then
    echo "verify: ✓ $name passed" >&2
  else
    failed=1
    report+=$'\n'"━━━━━━ $name FAILED ━━━━━━"$'\n'"$out"$'\n'
  fi
}

run_step "typecheck" "$TYPECHECK_CMD"
run_step "test" "$TEST_CMD"

if [ "$failed" -ne 0 ]; then
  {
    echo "verify: verification gate FAILED — fix the errors below before finishing."
    printf '%s\n' "$report"
  } >&2
  exit 2
fi

echo "verify: ✓ all checks passed (typecheck + test)" >&2
exit 0
