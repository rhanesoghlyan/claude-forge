#!/usr/bin/env bash
#
# PreToolUse secret guard (matcher: Read), plugin-hosted.
#
# Portable enforcement that travels WITH the plugin: blocks reads of .env files
# and anything under a secrets/ directory, in any repo, on any laptop — even one
# where the user-level permissions.deny rules haven't been set up yet. Blocks by
# exiting 2 with a message on stderr.
#
# NOTE: permissions.deny in settings.json is the authoritative, earlier gate
# (and the only thing that can deny outside of Read, e.g. Bash `cat`). Plugins
# cannot contribute deny rules, so this hook is a portable belt-and-suspenders
# backstop, not a replacement for the deny rules documented in the README.
set -uo pipefail

INPUT=""
if [ ! -t 0 ]; then INPUT="$(cat)"; fi

FILE="$(printf '%s' "$INPUT" | node -e "
let s=''; try { s = require('fs').readFileSync(0, 'utf8'); } catch (e) {}
let p=''; try { p = JSON.parse(s).tool_input.file_path || ''; } catch (e) {}
process.stdout.write(p);
")"

[ -z "$FILE" ] && exit 0

base="$(basename "$FILE")"
blocked=0
case "$FILE" in
  */secrets/*) blocked=1 ;;
esac
case "$base" in
  .env|.env.*) blocked=1 ;;
esac

if [ "$blocked" = "1" ]; then
  echo "secret-guard: blocked read of '$FILE' (matches .env / secrets/** policy)." >&2
  exit 2
fi
exit 0
