// The data side of Rex's pi review picker (pi-review-pick, scripts/review-pick.sh).
// Lists the files pending in `<git dir>/pi-review/` and accepts or rejects them whole.
// Single hunks are nvim's job (`gh`/`gH` in modules/features/nvim/nvim/lua/pi_review.lua),
// which the picker opens on enter. The review index holds each file's baseline, so
// `git diff` with GIT_INDEX_FILE pointed at it prints exactly what pi changed. See
// extensions/pi-review.ts for how it's filled.
//
// usage, from inside the repo:
//   pi-review list                     one row per pending file, for fzf
//   pi-review count                    how many files are pending
//   pi-review preview <kind> <path>    the file's diff, rendered by delta
//   pi-review accept  <kind> <path>    keep pi's changes: the file leaves review
//   pi-review reject  <kind> <path>    undo them: restore the baseline
//   pi-review accept-all | reject-all
//
// rows are tab-separated: kind, path, line, display. kind is F (a changed or new
// file) or D (a deleted one); line is the first change, where enter opens nvim.
import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";

const ESC = "\x1b[";
const DIM = `${ESC}2m`;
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
 * what a file's diff against its baseline adds up to: lines added and removed, the
 * first changed line (a deletion opens the line after it), and whether git sees it
 * as binary. `empty` when it matches its baseline.
 */
function statOf(rel) {
  const out = git(["diff", "-U0", "--no-color", "--no-ext-diff", "--no-renames", "--", rel], { index: true });
  let add = 0;
  let del = 0;
  let line;
  for (const l of out.split("\n")) {
    const m = /^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/.exec(l);
    if (m) {
      if (line === undefined) line = Math.max(m[2] === "0" ? +m[1] + 1 : +m[1], 1);
    } else if (l.startsWith("+") && !l.startsWith("+++")) {
      add++;
    } else if (l.startsWith("-") && !l.startsWith("---")) {
      del++;
    }
  }
  return { add, del, line: line ?? 1, binary: /^Binary files /m.test(out), empty: out === "" };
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

/** nvim's watcher on `<dir>` refreshes its buffers when anything in it changes. */
function poke() {
  fs.writeFileSync(path.join(repo.dir, "picker"), `${Date.now()}\n`);
}

// --- list -----------------------------------------------------------------------

function row(kind, rel, line, display) {
  return [kind, rel, line, display].join("\t");
}

/** one row per pending file, in path order. */
function rowsOf() {
  const rows = [];
  const deleted = deletedList();
  const base = baselines();
  const files = [...new Set([...base.keys(), ...deleted.keys()])].sort();
  for (const rel of files) {
    const file = path.join(repo.toplevel, rel);
    if (deleted.has(rel) || !fs.existsSync(file)) {
      if (base.has(rel) && !deleted.has(rel) && isCreated(rel)) continue; // created then removed: nothing left
      rows.push(row("D", rel, "", `${rel}  ${RED}deleted${RESET}`));
      continue;
    }
    const s = statOf(rel);
    if (s.empty) continue; // matches its baseline; nvim forgets it on next look
    const what = s.binary
      ? `${YELLOW}binary${RESET}`
      : [s.add && `${GREEN}+${s.add}${RESET}`, s.del && `${RED}-${s.del}${RESET}`].filter(Boolean).join(" ");
    const tag = isCreated(rel) ? `  ${DIM}new${RESET}` : "";
    rows.push(row("F", rel, s.line, `${rel}  ${what}${tag}`));
  }
  return rows;
}

function list() {
  const rows = rowsOf();
  if (rows.length === 0) rows.push(row("-", "", "", `${DIM}nothing pending${RESET}`));
  process.stdout.write(rows.join("\n") + "\n");
}

// --- preview --------------------------------------------------------------------

/** lines of unchanged code around each change in the preview. */
const CONTEXT = 10;

/**
 * a diff rendered by delta, stripped down from the gitconfig's pager look: one
 * column, no file or hunk header boxes (hunks are split by a blank line), and one
 * line-number column. `numbers` picks it: the file's line numbers now, or the old
 * ones for a deleted file, which has no new ones. Removed lines get no number.
 */
function delta(patch, numbers = "new") {
  const width = process.env.FZF_PREVIEW_COLUMNS ?? "100";
  const column = numbers === "new" ? "{np:>4} " : "{nm:>4} ";
  try {
    const out = execFileSync(
      "delta",
      [
        "--paging=never",
        `--width=${width}`,
        "--side-by-side=false",
        "--file-style=omit",
        "--hunk-header-style=omit",
        "--line-numbers",
        "--line-numbers-left-format=",
        `--line-numbers-right-format=${column}`,
      ],
      { input: patch, encoding: "utf8", maxBuffer: 64 << 20 },
    );
    // an omitted file header still leaves its blank line.
    return out.replace(/^(?:\s*(?:\x1b\[[0-9;]*[mK])*\s*\n)+/, "");
  } catch {
    return patch;
  }
}

function preview(kind, rel) {
  if (kind === "-") return console.log("pi hasn't changed anything here that's still pending.");
  if (kind === "D") {
    const blob = deletedList().get(rel) ?? baselines().get(rel)?.sha;
    const old = blob ? git(["cat-file", "blob", blob]) : "";
    const lines = old.split("\n");
    if (lines.at(-1) === "") lines.pop();
    const patch = [`--- a/${rel}`, "+++ /dev/null", `@@ -1,${lines.length} +0,0 @@`, ...lines.map((l) => "-" + l), ""];
    return process.stdout.write(delta(patch.join("\n"), "old"));
  }
  const diff = git(["diff", `-U${CONTEXT}`, "--no-color", "--no-ext-diff", "--", rel], { index: true });
  if (diff === "") return console.log("no changes left in this file; the list drops it on the next reload.");
  process.stdout.write(delta(diff));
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

function act(action, kind, rel) {
  if (kind === "F" || kind === "D") (action === "accept" ? acceptFile : rejectFile)(rel);
}

function all(action) {
  const files = new Set([...baselines().keys(), ...deletedList().keys()]);
  for (const rel of files) (action === "accept" ? acceptFile : rejectFile)(rel);
}

// --- main -----------------------------------------------------------------------

const [cmd, kind, rel] = process.argv.slice(2);
try {
  switch (cmd) {
    case "list":
      list();
      break;
    case "count":
      console.log(rowsOf().length);
      break;
    case "preview":
      preview(kind, rel);
      break;
    case "accept":
    case "reject":
      if (fs.existsSync(repo.dir)) {
        act(cmd, kind, rel);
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
      console.error("usage: pi-review list | count | preview|accept|reject <kind> <path> | accept-all | reject-all");
      process.exit(2);
  }
} catch (err) {
  // fzf runs actions with execute-silent, so this only shows if run by hand; the
  // list reloads either way and still shows the file.
  console.error(`pi-review ${cmd}: ${err.stderr?.toString().trim() || err.message}`);
  process.exit(1);
}
