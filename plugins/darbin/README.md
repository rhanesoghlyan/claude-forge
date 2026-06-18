# darbin

A portable **verification gate** for Claude Code, packaged as a plugin so the same gate
applies in every repo, on every laptop. It contains **zero secrets and zero repo-specific
config** — each repo supplies its own contract.

## What it does

Three hooks (`hooks/hooks.json`):

| Hook | Event | Behavior |
|------|-------|----------|
| **verify.sh** | `Stop` | Reads the current repo's `.claude/verify.json`, runs `typecheck` then `test`, and **blocks finishing** (exit 2) if either fails so the model self-corrects. Guarded by `stop_hook_active` to avoid infinite loops. |
| **format-file.sh** | `PostToolUse` (`Write\|Edit\|MultiEdit`) | Fast-formats (Prettier) and lints (ESLint) **only the changed file**. Never blocks, never runs the suite. |
| **secret-guard.sh** | `PreToolUse` (`Read`) | Blocks reads of `.env*` files and anything under `secrets/`. Portable backstop (see "Secret protection" below). |

`hooks/guard-diff.mjs` is a **placeholder, intentionally unregistered** — reserved for a
later reviewer phase.

The plugin reads each repo's contract at runtime from
`${CLAUDE_PROJECT_DIR}/.claude/verify.json`. The scripts themselves live in the plugin and
are referenced via `${CLAUDE_PLUGIN_ROOT}`.

## Per-repo requirement: `.claude/verify.json`

Every repo where you want the gate must contain a `.claude/verify.json` like:

```json
{
  "typecheck": "pnpm --filter client exec tsc --noEmit && pnpm --filter admin exec tsc -b",
  "lint": "pnpm --filter client exec eslint . && pnpm --filter admin exec eslint .",
  "test": "pnpm test"
}
```

Keys are optional; an empty/missing command for a step skips it. If `verify.json` is missing,
the Stop hook fails closed (exit 2) so an unconfigured repo doesn't silently skip the gate.

## Install

From the marketplace that ships this plugin (`forge`):

```
/plugin marketplace add <path-or-github-repo>
/plugin install darbin@forge
```

Then **restart Claude Code** (or `/reload-plugins`) — plugins load at startup.

## Secret protection (one-time per laptop)

Plugins **cannot** contribute permission/`deny` rules — only `settings.json` files can. So the
authoritative secret-deny rules must be set **once per laptop** in `~/.claude/settings.json`:

```json
{
  "permissions": {
    "deny": [
      "Read(./.env)",
      "Read(./.env.local)",
      "Read(./.env.development)",
      "Read(./.env.test)",
      "Read(./.env.production)",
      "Read(./**/.env)",
      "Read(./**/.env.local)",
      "Read(./**/.env.development)",
      "Read(./**/.env.test)",
      "Read(./**/.env.production)",
      "Read(./secrets/**)"
    ]
  }
}
```

The plugin's `secret-guard.sh` (PreToolUse) is a **portable backstop** that travels with the
plugin and blocks `.env*` / `secrets/` reads even before you've added the deny rules on a new
machine. It does not replace the deny rules — those are the earlier, authoritative gate.

## Machine-local config — never in this repo

Auth tokens, MCP credentials, and other per-machine settings go in
`~/.claude/settings.local.json` on each laptop. They must **never** be committed to this
plugin repo.
