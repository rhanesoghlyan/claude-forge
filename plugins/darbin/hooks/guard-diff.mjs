#!/usr/bin/env node
// guard-diff.mjs — flag newly-introduced verification suppressions in a diff.
//
// PLACEHOLDER STATUS: shipped but intentionally UNREGISTERED in hooks.json.
// A later reviewer phase wires it in. Until then it never runs as a hook.
//
// It is a DETECTOR, not a gate: it finds suppression-shaped changes and reports
// them (JSON on stdout, human summary on stderr) for the reviewer + human to judge.
// A finding is "explained" if the added line (or the line just above it) carries a
// reason — an eslint-style `-- reason` or a ticket key like ABC-123. Explained
// findings are reported but never cause a non-zero exit.
//
// Usage:
//   node guard-diff.mjs                 # diff working tree vs merge-base(detected base)
//   node guard-diff.mjs --base develop  # diff vs an explicit base ref
//   glab mr diff 1234 | node guard-diff.mjs --stdin
//   gh pr diff 1234  | node guard-diff.mjs --stdin
//   node guard-diff.mjs --strict        # exit 1 if any UNEXPLAINED high/med finding
//
// Exit codes: 0 = clean or all-explained (default). With --strict, 1 = unexplained
// high/med findings exist (lets a Stop hook treat it as a soft warning if you want).

import { execSync } from "node:child_process";
import { readFileSync } from "node:fs";

const args = process.argv.slice(2);
const opt = (f) => args.includes(f);
const val = (f) => { const i = args.indexOf(f); return i >= 0 ? args[i + 1] : undefined; };
const STRICT = opt("--strict");

function sh(cmd) { return execSync(cmd, { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }); }
function tryRev(ref) { try { sh(`git rev-parse --verify ${ref}`); return true; } catch { return false; } }

function detectBase() {
  try {
    const ref = sh("git symbolic-ref --quiet refs/remotes/origin/HEAD").trim();
    if (ref) return ref.replace("refs/remotes/", "");
  } catch { /* no origin/HEAD */ }
  for (const c of ["origin/main", "origin/master", "origin/develop", "main", "master", "develop"]) {
    if (tryRev(c)) return c;
  }
  return "HEAD~1";
}

function getDiff() {
  if (opt("--stdin")) return readFileSync(0, "utf8");
  const base = val("--base") || detectBase();
  const mb = sh(`git merge-base HEAD ${base}`).trim();
  // mb..worktree => everything added on this branch, committed AND uncommitted.
  return sh(`git diff --unified=0 ${mb}`);
}

// Patterns. Covers Jest/Vitest (.skip/.only/test.todo) AND Jasmine/Angular (xit/fit/fdescribe),
// so one guard serves both the GitHub freelance world and the GitLab work world.
const PATTERNS = [
  { id: "test-focus",    sev: "high", re: /(\.only\b|\bfit\(|\bfdescribe\()/,                 note: "focuses one test, silently disabling its siblings" },
  { id: "test-skip",     sev: "high", re: /(\.skip\b|\bxit\(|\bxdescribe\(|\.todo\b|\bpending\()/, note: "skips a test — green no longer proves it passes" },
  { id: "ts-ignore",     sev: "med",  re: /@ts-(ignore|nocheck)\b/,                            note: "silences the type checker for the next line/file" },
  { id: "any-cast",      sev: "med",  re: /(\bas\s+any\b|:\s*any\b|\bas\s+unknown\s+as\b)/,     note: "widens to any — defeats the type that would have caught a bug" },
  { id: "lint-disable",  sev: "med",  re: /eslint-disable/,                                    note: "disables a lint rule" },
  { id: "ts-expect",     sev: "low",  re: /@ts-expect-error\b/,                                note: "expected type error — fine if justified, masks regressions if not" },
];

const CONFIG_RE = /(tsconfig.*\.json|\.eslintrc.*|eslint\.config\.|jest\.config\.|vitest\.config\.|\.nycrc.*|karma\.conf\.)/;
const TICKET_RE = /[A-Z][A-Z0-9]+-\d+/;
const REASON_RE = /\s--\s|\/\/.*\b(because|reason|todo)\b/i;

function explained(line, prev) {
  const has = (s) => s && (TICKET_RE.test(s) || REASON_RE.test(s));
  return has(line) || has(prev);
}

function parse(diff) {
  const findings = [];
  let file = null, newLine = 0, prevAdded = null;
  for (const raw of diff.split("\n")) {
    if (raw.startsWith("+++ ")) {
      file = raw.slice(4).replace(/^b\//, "").trim();
      if (file !== "/dev/null" && CONFIG_RE.test(file)) {
        findings.push({ id: "config-touch", sev: "high", file, line: 0,
          text: "(file modified)", explained: false,
          note: "edits a typecheck/lint/test config — could be loosening the gate; needs eyes" });
      }
      continue;
    }
    if (raw.startsWith("@@")) {
      const m = raw.match(/\+(\d+)/); newLine = m ? parseInt(m[1], 10) : 0; prevAdded = null; continue;
    }
    if (raw.startsWith("+") && !raw.startsWith("+++")) {
      const text = raw.slice(1);
      for (const p of PATTERNS) {
        if (p.re.test(text)) {
          findings.push({ id: p.id, sev: p.sev, file, line: newLine, text: text.trim(),
            explained: explained(text, prevAdded), note: p.note });
        }
      }
      prevAdded = text; newLine++;
    }
  }
  return findings;
}

const findings = parse(getDiff());
const sevRank = { high: 0, med: 1, low: 2 };
findings.sort((a, b) => sevRank[a.sev] - sevRank[b.sev]);

const unexplained = findings.filter((f) => !f.explained && f.sev !== "low");
const summary = {
  total: findings.length,
  high: findings.filter((f) => f.sev === "high").length,
  med: findings.filter((f) => f.sev === "med").length,
  low: findings.filter((f) => f.sev === "low").length,
  unexplained: unexplained.length,
};

// JSON for the reviewer subagent / hook to consume.
process.stdout.write(JSON.stringify({ summary, findings }, null, 2) + "\n");

// Human summary for the terminal / Stop-hook notice.
if (findings.length === 0) {
  process.stderr.write("guard-diff: no new suppressions in the diff.\n");
} else {
  process.stderr.write(`\nguard-diff: ${findings.length} new suppression(s) — ${summary.unexplained} unexplained\n`);
  for (const f of findings) {
    const tag = f.explained ? "ok " : "??!";
    const loc = f.line ? `${f.file}:${f.line}` : f.file;
    process.stderr.write(`  [${tag}] ${f.sev.toUpperCase().padEnd(4)} ${f.id.padEnd(12)} ${loc}\n        ${f.note}\n`);
  }
  process.stderr.write("\n  [ok ] = carries a reason/ticket. [??!] = unexplained — justify in-line or remove.\n\n");
}

process.exit(STRICT && unexplained.length > 0 ? 1 : 0);
