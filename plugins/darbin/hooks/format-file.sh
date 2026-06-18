#!/usr/bin/env bash
#
# PostToolUse fast check (matcher: Write|Edit|MultiEdit), plugin-hosted.
#
# Observe-only and file-scoped: formats the single changed file with Prettier
# and lints it with ESLint. Never runs the test suite or a full-repo check, and
# never blocks (always exits 0) — it just keeps edited files tidy and surfaces
# lint output for the model to notice.
#
# Lives in the plugin, so it resolves the repo via CLAUDE_PROJECT_DIR (set by
# Claude Code) or $1 for standalone runs. Being non-blocking, it exits 0 quietly
# if it cannot determine the repo rather than guessing.
set -uo pipefail

PROJECT_DIR="${1:-${CLAUDE_PROJECT_DIR:-}}"
[ -z "$PROJECT_DIR" ] && exit 0

INPUT=""
if [ ! -t 0 ]; then INPUT="$(cat)"; fi

FILE="$(printf '%s' "$INPUT" | node -e "
let s=''; try { s = require('fs').readFileSync(0, 'utf8'); } catch (e) {}
let p=''; try { p = JSON.parse(s).tool_input.file_path || ''; } catch (e) {}
process.stdout.write(p);
")"

# Nothing actionable if we can't resolve the file or it no longer exists.
[ -z "$FILE" ] && exit 0
[ -f "$FILE" ] || exit 0

cd "$PROJECT_DIR" || exit 0

# 1) Prettier — formats anything in the repo's lint-staged glob.
case "$FILE" in
  *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs|*.json|*.css|*.md)
    pnpm exec prettier --write "$FILE" >/dev/null 2>&1 || true
    ;;
esac

# 2) ESLint — only JS/TS sources, run from the nearest dir holding a flat config
#    (ESLint resolves eslint.config.* from cwd, not from the target file).
case "$FILE" in
  *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs)
    dir="$(cd "$(dirname "$FILE")" && pwd)"
    while [ "$dir" != "/" ]; do
      ls "$dir"/eslint.config.* >/dev/null 2>&1 && break
      [ "$dir" = "$PROJECT_DIR" ] && break
      dir="$(dirname "$dir")"
    done
    if ls "$dir"/eslint.config.* >/dev/null 2>&1; then
      ( cd "$dir" && pnpm exec eslint "$FILE" ) || true
    fi
    ;;
esac

exit 0
