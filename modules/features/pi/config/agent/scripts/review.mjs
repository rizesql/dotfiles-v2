// The data side of Rex's pi review picker (pi-review-pick, scripts/review-pick.sh).
// Lists the hunks pending in `<git dir>/pi-review/` and accepts or rejects them, the
// way nvim's `gh`/`gH` do (modules/features/nvim/nvim/lua/pi_review.lua). The review
// index holds each file's baseline, so `git diff` with GIT_INDEX_FILE pointed at it
// prints exactly what pi changed. See extensions/pi-review.ts for how it's filled.
//
// usage, from inside the repo:
//   pi-review list                        one row per file and hunk, for fzf
//   pi-review count                       how many things are pending: hunks,
//                                         deleted files, binary files
//   pi-review preview <kind> <path> [key] a delta-rendered diff of a row
//   pi-review accept  <kind> <path> [key] keep the change: write it into the baseline
//   pi-review reject  <kind> <path> [key] undo the change in the worktree
//   pi-review accept-all | reject-all
//
// rows are tab-separated: kind, path, key, line, display. kind is F (a file), H (a
// hunk), or D (a deleted file). a hunk's key is a hash of its lines plus which copy
// of those lines it is, not its position: positions shift as other hunks are
// accepted or rejected. an action recomputes the diff and finds the hunk by key; if
// the file changed since the list was drawn and the key is gone, it does nothing.
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";

const ESC = "\x1b[";
const DIM = `${ESC}2m`;
const BOLD = `${ESC}1m`;
const RED = `${ESC}31m`;
const GREEN = `${ESC}32m`;
const YELLOW = `${ESC}33m`;
const RESET = `${ESC}0m`;

function git(args, opts = {}) {
  return execFileSync("git", ["-c", "core.quotePath=false", ...args], {
    cwd: opts.cwd ?? repo.toplevel,
    env: opts.index ? { ...process.env, GIT_INDEX_FILE: repo.index } : process.env,
    input: opts.input,
    encoding: opts.raw ? "buffer" : "utf8",
    stdio: ["pipe", "pipe", "pipe"],
    maxBuffer: 64 << 20,
  });
}

const repo = (() => {
  let toplevel, gitDir;
  try {
    const out = git(["rev-parse", "--show-toplevel", "--absolute-git-dir"], { cwd: process.cwd() });
    [toplevel, gitDir] = out.trim().split("\n");
  } catch {
    console.error("pi-review: not in a git repo");
    process.exit(1);
  }
  const dir = path.join(gitDir, "pi-review");
  return { toplevel, dir, index: path.join(dir, "index") };
})();

const readLines = (name) => {
  const file = path.join(repo.dir, name);
  return fs.existsSync(file) ? fs.readFileSync(file, "utf8").split("\n").filter(Boolean) : [];
};
const writeLines = (name, lines) =>
  fs.writeFileSync(path.join(repo.dir, name), lines.length ? lines.join("\n") + "\n" : "");

/** path -> blob, from `<dir>/deleted`: files bash deleted during a run. */
function deletedList() {
  const map = new Map();
  for (const line of readLines("deleted")) {
    const tab = line.indexOf("\t");
    map.set(line.slice(tab + 1), line.slice(0, tab));
  }
  return map;
}

/** path -> { mode, sha } for every file in the review index. */
function baselines() {
  const map = new Map();
  if (!fs.existsSync(repo.index)) return map;
  for (const entry of git(["ls-files", "-s", "-z"], { index: true }).split("\0")) {
    if (!entry) continue;
    const [meta, rel] = entry.split("\t");
    const [mode, sha] = meta.split(" ");
    map.set(rel, { mode, sha });
  }
  return map;
}

/**
 * a file's pending hunks, from a zero-context diff against its baseline. `binary`
 * when git can't diff it as text; those only get file-level actions.
 */
function hunksOf(rel) {
  const out = git(["diff", "-U0", "--no-color", "--no-ext-diff", "--no-renames", "--", rel], { index: true });
  const lines = out.split("\n");
  if (lines.at(-1) === "") lines.pop();
  const hunks = [];
  let cur;
  for (const line of lines) {
    const m = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/.exec(line);
    if (m) {
      cur = {
        oldStart: +m[1],
        oldLen: m[2] === undefined ? 1 : +m[2],
        newStart: +m[3],
        newLen: m[4] === undefined ? 1 : +m[4],
        body: [],
      };
      hunks.push(cur);
    } else if (cur && /^[-+\\]/.test(line)) {
      cur.body.push(line);
    }
  }
  // two hunks can have the same lines (the same edit twice in a file): the key
  // counts copies so each still has its own.
  const seen = new Map();
  for (const h of hunks) {
    const hash = createHash("sha1").update(h.body.join("\n")).digest("hex").slice(0, 12);
    const n = seen.get(hash) ?? 0;
    seen.set(hash, n + 1);
    h.key = `${hash}.${n}`;
    // a deletion has no new lines; it sits after newStart, so open the line below.
    h.line = Math.max(h.newLen === 0 ? h.newStart + 1 : h.newStart, 1);
  }
  return { hunks, binary: hunks.length === 0 && /^Binary files /m.test(out), empty: out === "" };
}

/** a C-quoted path, as git writes names with odd characters, so `git apply` reads it back. */
function quote(p) {
  if (!/[\s"\\\x00-\x1f\x7f]/.test(p)) return p;
  return `"${p.replace(/[\\"]/g, "\\$&").replace(/\t/g, "\\t").replace(/\n/g, "\\n")}"`;
}

function patchOf(rel, h) {
  const a = quote(`a/${rel}`);
  const b = quote(`b/${rel}`);
  return [
    `diff --git ${a} ${b}`,
    `--- ${a}`,
    `+++ ${b}`,
    `@@ -${h.oldStart},${h.oldLen} +${h.newStart},${h.newLen} @@`,
    ...h.body,
    "",
  ].join("\n");
}

function isCreated(rel) {
  return readLines("created").includes(rel);
}

/** stop reviewing a file, as `forget()` in pi_review.lua does. */
function forget(rel) {
  git(["update-index", "--force-remove", "--", rel], { index: true });
  const created = readLines("created");
  if (created.includes(rel)) writeLines("created", created.filter((r) => r !== rel));
}

function trash(file) {
  try {
    execFileSync("trash", [file], { stdio: "ignore" });
  } catch {
    fs.rmSync(file, { force: true });
  }
}

/** after a hunk action: done files leave the review, emptied files pi created go. */
function settle(rel) {
  const file = path.join(repo.toplevel, rel);
  if (!fs.existsSync(file)) return;
  if (isCreated(rel) && fs.statSync(file).size === 0) {
    trash(file);
    forget(rel);
  } else if (hunksOf(rel).empty) {
    forget(rel);
  }
}

/** nvim's watcher on `<dir>` refreshes its buffers when anything in it changes. */
function poke() {
  fs.writeFileSync(path.join(repo.dir, "picker"), `${Date.now()}\n`);
}

// --- list -----------------------------------------------------------------------

function row(kind, rel, key, line, display) {
  return [kind, rel, key, line, display].join("\t");
}

function firstChange(h) {
  const l = h.body.find((x) => x.startsWith("+")) ?? h.body.find((x) => x.startsWith("-")) ?? "";
  return l.slice(1).trim().slice(0, 80);
}

/** the list's rows; `pending` counts what has to be accepted or rejected. */
function rowsOf() {
  const rows = [];
  let pending = 0;
  const deleted = deletedList();
  const base = baselines();
  const files = [...new Set([...base.keys(), ...deleted.keys()])].sort();
  for (const rel of files) {
    const file = path.join(repo.toplevel, rel);
    if (deleted.has(rel) || !fs.existsSync(file)) {
      if (base.has(rel) && !deleted.has(rel) && isCreated(rel)) continue; // created then removed: nothing left
      rows.push(row("D", rel, "", "", `${BOLD}${rel}${RESET}  ${RED}deleted${RESET}`));
      pending++;
      continue;
    }
    const { hunks, binary } = hunksOf(rel);
    if (hunks.length === 0 && !binary) continue; // matches its baseline; nvim forgets it on next look
    const what = binary
      ? `${YELLOW}binary${RESET}`
      : `${DIM}${hunks.length} hunk${hunks.length === 1 ? "" : "s"}${RESET}`;
    const tag = isCreated(rel) ? `  ${GREEN}new${RESET}` : "";
    rows.push(row("F", rel, "", hunks[0]?.line ?? 1, `${BOLD}${rel}${RESET}  ${what}${tag}`));
    pending += binary ? 1 : hunks.length;
    for (const h of hunks) {
      const add = h.body.filter((l) => l.startsWith("+")).length;
      const del = h.body.filter((l) => l.startsWith("-")).length;
      const counts = [add && `${GREEN}+${add}${RESET}`, del && `${RED}-${del}${RESET}`].filter(Boolean).join(" ");
      rows.push(row("H", rel, h.key, h.line, `   ${DIM}:${h.line}${RESET}  ${counts}  ${DIM}${firstChange(h)}${RESET}`));
    }
  }
  return { rows, pending };
}

function list() {
  const { rows } = rowsOf();
  if (rows.length === 0) rows.push(row("-", "", "", "", `${DIM}nothing pending${RESET}`));
  process.stdout.write(rows.join("\n") + "\n");
}

// --- preview --------------------------------------------------------------------

function delta(patch) {
  const width = process.env.FZF_PREVIEW_COLUMNS ?? "100";
  try {
    return execFileSync("delta", ["--paging=never", `--width=${width}`, "--side-by-side=hunk,120"], {
      input: patch,
      encoding: "utf8",
      maxBuffer: 64 << 20,
    });
  } catch {
    return patch;
  }
}

/** one hunk with up to 3 lines of context from the worktree around it. */
function hunkWithContext(rel, h) {
  const now = fs.readFileSync(path.join(repo.toplevel, rel), "utf8").split("\n");
  if (now.at(-1) === "") now.pop();
  // newStart is the line before the hunk when it deletes only.
  const first = h.newLen === 0 ? h.newStart + 1 : h.newStart;
  const after = h.newLen === 0 ? h.newStart + 1 : h.newStart + h.newLen;
  const before = now.slice(Math.max(first - 1 - 3, 0), Math.max(first - 1, 0));
  const tail = now.slice(after - 1, after - 1 + 3);
  const oldFirst = h.oldLen === 0 ? h.oldStart + 1 : h.oldStart;
  return {
    ...h,
    oldStart: oldFirst - before.length,
    oldLen: h.oldLen + before.length + tail.length,
    newStart: first - before.length,
    newLen: h.newLen + before.length + tail.length,
    body: [...before.map((l) => " " + l), ...h.body, ...tail.map((l) => " " + l)],
  };
}

function preview(kind, rel, key) {
  if (kind === "-") return console.log("pi hasn't changed anything here that's still pending.");
  if (kind === "D") {
    const blob = deletedList().get(rel) ?? baselines().get(rel)?.sha;
    const old = blob ? git(["cat-file", "blob", blob]) : "";
    const lines = old.split("\n");
    if (lines.at(-1) === "") lines.pop();
    const patch = [`--- a/${rel}`, "+++ /dev/null", `@@ -1,${lines.length} +0,0 @@`, ...lines.map((l) => "-" + l), ""];
    return process.stdout.write(delta(patch.join("\n")));
  }
  if (kind === "F") {
    return process.stdout.write(delta(git(["diff", "--no-color", "--no-ext-diff", "--", rel], { index: true })));
  }
  const h = hunksOf(rel).hunks.find((x) => x.key === key);
  if (!h) return console.log("this hunk changed since the list was drawn; it reloads after the next action.");
  process.stdout.write(delta(patchOf(rel, hunkWithContext(rel, h))));
}

// --- actions --------------------------------------------------------------------

function acceptFile(rel) {
  const deleted = deletedList();
  if (deleted.has(rel)) {
    deleted.delete(rel);
    writeLines("deleted", [...deleted].map(([r, b]) => `${b}\t${r}`));
  }
  forget(rel);
}

function rejectFile(rel) {
  const file = path.join(repo.toplevel, rel);
  const deleted = deletedList();
  if (deleted.has(rel)) {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, git(["cat-file", "blob", deleted.get(rel)], { raw: true }));
    deleted.delete(rel);
    writeLines("deleted", [...deleted].map(([r, b]) => `${b}\t${r}`));
    return;
  }
  if (isCreated(rel)) {
    if (fs.existsSync(file)) trash(file);
  } else if (baselines().has(rel)) {
    git(["checkout-index", "-f", "--", rel], { index: true });
  }
  forget(rel);
}

function hunkAction(action, rel, key) {
  const h = hunksOf(rel).hunks.find((x) => x.key === key);
  if (!h) return;
  const patch = patchOf(rel, h);
  if (action === "accept") {
    git(["apply", "--cached", "--unidiff-zero", "-"], { index: true, input: patch });
  } else {
    git(["apply", "-R", "--unidiff-zero", "-"], { input: patch });
  }
  settle(rel);
}

function act(action, kind, rel, key) {
  if (kind === "H") hunkAction(action, rel, key);
  else if (kind === "F" || kind === "D") (action === "accept" ? acceptFile : rejectFile)(rel);
}

function all(action) {
  const files = new Set([...baselines().keys(), ...deletedList().keys()]);
  for (const rel of files) (action === "accept" ? acceptFile : rejectFile)(rel);
}

// --- main -----------------------------------------------------------------------

const [cmd, kind, rel, key] = process.argv.slice(2);
try {
  switch (cmd) {
    case "list":
      list();
      break;
    case "count":
      console.log(rowsOf().pending);
      break;
    case "preview":
      preview(kind, rel, key);
      break;
    case "accept":
    case "reject":
      if (fs.existsSync(repo.dir)) {
        act(cmd, kind, rel, key);
        poke();
      }
      break;
    case "accept-all":
    case "reject-all":
      if (fs.existsSync(repo.dir)) {
        all(cmd.slice(0, 6));
        poke();
      }
      break;
    default:
      console.error("usage: pi-review list | count | preview|accept|reject <kind> <path> [key] | accept-all | reject-all");
      process.exit(2);
  }
} catch (err) {
  // fzf runs actions with execute-silent, so this only shows if run by hand; the
  // list reloads either way and still shows the hunk.
  console.error(`pi-review ${cmd}: ${err.stderr?.toString().trim() || err.message}`);
  process.exit(1);
}
