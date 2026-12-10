/**
 * records what each file looked like before pi first touched it, so nvim can show
 * pi's edits as reviewable hunks.
 *
 * before every `edit` / `write`, the file's current content goes into a private git
 * index at `<git dir>/pi-review/index`, unless it already has a baseline there. the
 * real staging area is never touched. files pi creates get an empty baseline and are
 * listed in `<git dir>/pi-review/created`, so rejecting all of one deletes it.
 * `<git dir>/pi-review/last-run` is rewritten at `agent_end`; nvim watches the
 * directory and refreshes (modules/features/nvim/nvim/lua/pi_review.lua).
 *
 * `edit` / `write` aren't the only writers: bash runs `sed -i`, formatters and
 * codegen. so the cwd's repo is also snapshotted at `agent_start` and `agent_end`
 * (see `snapshot`), and every file that differs between the two and has no baseline
 * yet gets one from the start snapshot. what changed in between is attributed to pi,
 * your own edits during a run included.
 *
 * edits you make between runs are folded into the baselines of pending files, as
 * zed's action log does (`apply_non_conflicting_edits` in
 * crates/action_log/src/action_log.rs), so they don't show up as pi's hunks. the
 * `agent_end` snapshot's tree is kept in `<git dir>/pi-review/end-tree`; the next
 * `agent_start` diffs it against the worktree (see `foldUserEdits`).
 *
 * pi works from what it remembers writing. so `before_agent_start` also tells it what
 * changed in the repo since this session's last `agent_end`: rejected hunks, your
 * edits, a branch switch. the message is `<stat> + <diff>`, or just the stat when the
 * diff is over `USER_DIFF_MAX_LINES`. the last end tree for this is kept in memory, per
 * session, so a fresh session or a `/reload` starts without one and says nothing on
 * its first run; `end-tree` on disk is shared with other sessions in the repo.
 *
 * in Rex, `agent_end` also runs `rex do review_sync repo=<toplevel>` on pi's pane for
 * each repo that got new baselines, which shows a `review · <n>` capsule in pi's
 * window (modules/features/rex/config/rizesql/review.lua). Detached, so a slow or
 * missing Rex never holds up pi.
 *
 * a file deleted during the run goes to `<git dir>/pi-review/deleted` as
 * `<blob>\t<path>` instead of the index: nvim forgets index entries whose file is
 * gone (`M.pending`), and has no buffer to show a deletion in anyway. nothing reads
 * the list yet; it's for the hunk picker (modules/features/pi/TODO.md).
 *
 * fails open: if anything here throws, the edit still runs, just without a baseline.
 */

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Text } from "@earendil-works/pi-tui";
import { execFile, execFileSync, spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import { promisify } from "node:util";
import { resolveToAbsolute } from "#core/fs.ts";

interface Repo {
  toplevel: string;
  reviewDir: string;
}

function git(cwd: string, args: string[], opts: { env?: NodeJS.ProcessEnv; input?: string } = {}) {
  return execFileSync("git", args, {
    cwd,
    env: opts.env ?? process.env,
    input: opts.input,
    encoding: "utf8",
    stdio: ["pipe", "pipe", "ignore"],
  }).trim();
}

/** the file's repo and its path inside it, or undefined outside a git repo. */
function locate(file: string): { repo: Repo; rel: string } | undefined {
  // `write` can create directories, so start from the closest one that exists.
  let dir = path.dirname(file);
  while (!fs.existsSync(dir)) {
    const parent = path.dirname(dir);
    if (parent === dir) return undefined;
    dir = parent;
  }

  let toplevel: string;
  let gitDir: string;
  try {
    toplevel = git(dir, ["rev-parse", "--show-toplevel"]);
    gitDir = git(dir, ["rev-parse", "--absolute-git-dir"]);
  } catch {
    return undefined;
  }

  // git reports resolved paths; resolve ours too so symlinked checkouts line up.
  const real = path.join(fs.realpathSync(dir), path.relative(dir, file));
  const rel = path.relative(toplevel, real);
  if (rel.startsWith("..") || path.isAbsolute(rel)) return undefined;
  return { repo: { toplevel, reviewDir: path.join(gitDir, "pi-review") }, rel };
}

/** store the file's current content as its baseline, unless it already has one. */
function recordBaseline(file: string) {
  const found = locate(file);
  if (!found) return undefined;
  const { repo, rel } = found;

  fs.mkdirSync(repo.reviewDir, { recursive: true });
  const env = { ...process.env, GIT_INDEX_FILE: path.join(repo.reviewDir, "index") };
  if (git(repo.toplevel, ["ls-files", "--", rel], { env }) !== "") return repo;

  let sha: string;
  if (fs.existsSync(file)) {
    sha = git(repo.toplevel, ["hash-object", "-w", "--no-filters", "--", file]);
  } else {
    sha = git(repo.toplevel, ["hash-object", "-w", "--stdin"], { input: "" });
    fs.appendFileSync(path.join(repo.reviewDir, "created"), rel + "\n");
  }
  git(repo.toplevel, ["update-index", "--add", "--cacheinfo", `100644,${sha},${rel}`], { env });
  return repo;
}

const execFileAsync = promisify(execFile);

async function gitAsync(cwd: string, args: string[], env: NodeJS.ProcessEnv = process.env) {
  const { stdout } = await execFileAsync("git", args, { cwd, env, encoding: "utf8", maxBuffer: 64 << 20 });
  // trimEnd: `--stat` lines start with a space.
  return stdout.trimEnd();
}

interface Snapshot {
  toplevel: string;
  reviewDir: string;
  tree: string;
}

/**
 * the worktree as a tree object: tracked files plus untracked ones `.gitignore`
 * doesn't exclude, written into the repo's object store. async, since t3code-sized
 * repos take ~190 ms and pi awaits `agent_start` before its first request.
 *
 * it works on a copy of the real index, so git only re-hashes files whose stat
 * changed, and the real staging area is never touched. caveat: `git add` runs clean
 * filters (LFS, autocrlf) and `recordBaseline` doesn't, so a filtered file's baseline
 * can come out as its filtered form. unused in these repos.
 */
async function snapshot(cwd: string): Promise<Snapshot | undefined> {
  let toplevel: string;
  let gitDir: string;
  try {
    toplevel = await gitAsync(cwd, ["rev-parse", "--show-toplevel"]);
    gitDir = await gitAsync(cwd, ["rev-parse", "--absolute-git-dir"]);
  } catch {
    return undefined;
  }
  const reviewDir = path.join(gitDir, "pi-review");
  fs.mkdirSync(reviewDir, { recursive: true });

  // --git-path, not <git dir>/index: a linked worktree keeps its index elsewhere.
  const realIndex = path.resolve(toplevel, await gitAsync(toplevel, ["rev-parse", "--git-path", "index"]));
  // unique per call, so two pi sessions in one repo don't share a temp index.
  const tmpIndex = path.join(reviewDir, `snapshot-index-${randomUUID()}`);
  try {
    if (fs.existsSync(realIndex)) fs.copyFileSync(realIndex, tmpIndex);
    const env = { ...process.env, GIT_INDEX_FILE: tmpIndex };
    await gitAsync(toplevel, ["add", "-A"], env);
    const tree = await gitAsync(toplevel, ["write-tree"], env);
    return { toplevel, reviewDir, tree };
  } finally {
    fs.rmSync(tmpIndex, { force: true });
  }
}

/**
 * give every file that changed between two snapshots a baseline from the first one,
 * unless it already has one. returns how many files got a baseline or a `deleted`
 * line.
 */
async function recordChanges(start: Snapshot, end: Snapshot): Promise<number> {
  const { toplevel, reviewDir } = start;
  const env = { ...process.env, GIT_INDEX_FILE: path.join(reviewDir, "index") };
  const raw = await gitAsync(toplevel, ["diff-tree", "-r", "-z", "--no-renames", start.tree, end.tree]);
  if (raw === "") return 0;

  const pending = new Set((await gitAsync(toplevel, ["ls-files", "-z"], env)).split("\0").filter(Boolean));
  const deletedFile = path.join(reviewDir, "deleted");
  const deleted = new Set(
    fs.existsSync(deletedFile)
      ? fs.readFileSync(deletedFile, "utf8").split("\n").filter(Boolean).map((l) => l.slice(l.indexOf("\t") + 1))
      : [],
  );

  const emptyBlob = git(toplevel, ["hash-object", "-w", "--stdin"], { input: "" });
  const indexInfo: string[] = [];
  const created: string[] = [];
  const gone: string[] = [];
  // -z --raw: ":<old mode> <new mode> <old sha> <new sha> <status>\0<path>\0" per file.
  const fields = raw.split("\0");
  for (let i = 0; i + 1 < fields.length; i += 2) {
    const [oldMode, newMode, oldSha, , status] = fields[i].slice(1).split(" ");
    const rel = fields[i + 1];
    if (pending.has(rel) || deleted.has(rel)) continue;
    // symlinks and submodules have no text to review.
    const mode = status === "A" ? newMode : oldMode;
    if (mode !== "100644" && mode !== "100755") continue;
    if (status === "A") {
      indexInfo.push(`${mode} ${emptyBlob}\t${rel}`);
      created.push(rel);
    } else if (status === "D") {
      gone.push(`${oldSha}\t${rel}`);
    } else {
      indexInfo.push(`${mode} ${oldSha}\t${rel}`);
    }
  }

  if (indexInfo.length > 0) {
    git(toplevel, ["update-index", "--index-info"], { env, input: indexInfo.join("\n") + "\n" });
  }
  if (created.length > 0) fs.appendFileSync(path.join(reviewDir, "created"), created.join("\n") + "\n");
  if (gone.length > 0) fs.appendFileSync(deletedFile, gone.join("\n") + "\n");
  return indexInfo.length + gone.length;
}

/**
 * fold what changed between the last `agent_end` and now into the baselines of
 * pending files. per file a 3-way merge: current = the baseline, base = the file at
 * `agent_end`, other = the file now. so the edits you made since are applied to the
 * baseline wherever they don't touch pi's hunks. where they overlap or sit next to
 * one, `--ours` keeps the baseline, and the hunk shows pi's change and yours
 * together. an accepted or rejected hunk merges cleanly either way.
 *
 * skips files pi created (their baseline is empty, all of it is pi's) and files you
 * deleted (nvim forgets those). returns how many baselines changed.
 *
 * the end tree belongs to the repo, not the session: another pi session's mid-run
 * edits between this one's runs get folded in as yours.
 */
async function foldUserEdits(now: Snapshot): Promise<number> {
  const { toplevel, reviewDir } = now;
  const endTreeFile = path.join(reviewDir, "end-tree");
  if (!fs.existsSync(endTreeFile)) return 0;
  const endTree = fs.readFileSync(endTreeFile, "utf8").trim();
  if (endTree === "" || endTree === now.tree) return 0;
  // gc may have pruned it after weeks without a run.
  try {
    await gitAsync(toplevel, ["cat-file", "-e", `${endTree}^{tree}`]);
  } catch {
    return 0;
  }

  const env = { ...process.env, GIT_INDEX_FILE: path.join(reviewDir, "index") };
  // "<mode> <sha> <stage>\t<path>\0" per pending file.
  const baselines = new Map<string, { mode: string; sha: string }>();
  for (const entry of (await gitAsync(toplevel, ["ls-files", "-s", "-z"], env)).split("\0")) {
    if (entry === "") continue;
    const [meta, rel] = entry.split("\t");
    const [mode, sha] = meta.split(" ");
    baselines.set(rel, { mode, sha });
  }
  if (baselines.size === 0) return 0;
  const createdFile = path.join(reviewDir, "created");
  const created = new Set(fs.existsSync(createdFile) ? fs.readFileSync(createdFile, "utf8").split("\n") : []);

  const raw = await gitAsync(toplevel, ["diff-tree", "-r", "-z", "--no-renames", endTree, now.tree]);
  const fields = raw.split("\0");
  const indexInfo: string[] = [];
  for (let i = 0; i + 1 < fields.length; i += 2) {
    const [, , endSha, nowSha, status] = fields[i].slice(1).split(" ");
    const rel = fields[i + 1];
    const baseline = baselines.get(rel);
    if (status !== "M" || !baseline || created.has(rel)) continue;
    let merged: string;
    try {
      merged = await gitAsync(toplevel, ["merge-file", "--object-id", "--ours", baseline.sha, endSha, nowSha]);
    } catch {
      // binary files, or a blob gone missing: leave the baseline alone.
      continue;
    }
    if (merged !== baseline.sha) indexInfo.push(`${baseline.mode} ${merged}\t${rel}`);
  }
  if (indexInfo.length > 0) {
    git(toplevel, ["update-index", "--index-info"], { env, input: indexInfo.join("\n") + "\n" });
  }
  return indexInfo.length;
}

/** tell Rex's review_sync action about `toplevel`, when pi runs in a Rex terminal. */
function syncRexCapsule(toplevel: string) {
  const block = process.env.REX_BLOCK;
  const bin = process.env.REX_BIN_DIR;
  if (!block || !bin) return;
  const rex = path.join(bin, "rex");
  if (!fs.existsSync(rex)) return;
  const child = spawn(rex, ["do", "-b", block, "review_sync", `repo=${toplevel}`], {
    detached: true,
    stdio: "ignore",
  });
  child.on("error", () => {});
  child.unref();
}

/** past this many diff lines, pi gets only the `--stat` and re-reads what it needs. */
const USER_DIFF_MAX_LINES = 300;
const USER_CHANGES_TYPE = "pi-review-user-changes";

interface UserChanges {
  files: number;
  /** false when the diff was over USER_DIFF_MAX_LINES and only the stat was sent */
  full: boolean;
}

/** what changed between two trees, as the message pi gets, or undefined if nothing. */
async function describeUserChanges(
  toplevel: string,
  from: string,
  to: string,
): Promise<{ content: string; details: UserChanges } | undefined> {
  if (from === to) return undefined;
  const opts = ["--no-color", "--no-ext-diff", "--find-renames"];
  const stat = await gitAsync(toplevel, ["diff", ...opts, "--stat=100", from, to]);
  if (stat === "") return undefined;
  const files = (await gitAsync(toplevel, ["diff", ...opts, "--name-only", from, to])).split("\n").filter(Boolean).length;
  const diff = await gitAsync(toplevel, ["diff", ...opts, from, to]);
  const full = diff.split("\n").length <= USER_DIFF_MAX_LINES;
  const content = [
    "Since your last turn, the files below changed outside your tools: the user's edits, hunks the user rejected in",
    "review, or a branch switch. The working tree is the source of truth. Don't redo a change that was reverted here",
    "unless asked, and re-read a file before editing it.",
    "",
    "```",
    stat,
    "```",
    ...(full
      ? ["", "```diff", diff, "```"]
      : ["", `The diff is over ${USER_DIFF_MAX_LINES} lines and was left out; read the files you need.`]),
  ].join("\n");
  return { content, details: { files, full } };
}

export default function piReview(pi: ExtensionAPI) {
  // review dir -> repo toplevel, for review dirs touched since the last agent_end
  const touched = new Map<string, string>();
  // the cwd repo's worktree at agent_start, undefined outside a repo or on failure
  let start: Snapshot | undefined;
  // this session's last agent_end snapshot, for the "since your last turn" message
  let lastEnd: Snapshot | undefined;
  // taken in before_agent_start and reused by agent_start, which follows right away.
  // a run aborted in between never reaches agent_start, so it expires.
  let early: { snap: Snapshot; at: number } | undefined;

  // collapsed: one line, so it doesn't push the conversation around. expanded: what pi got.
  pi.registerMessageRenderer<UserChanges>(USER_CHANGES_TYPE, (message, options, theme) => {
    const d = message.details;
    const n = d ? `${d.files} file${d.files === 1 ? "" : "s"}` : "files";
    let text = theme.fg("dim", `told pi about your changes since its last turn: ${n}`);
    if (d && !d.full) text += theme.fg("dim", " (stat only)");
    if (options.expanded) {
      text += "\n" + (typeof message.content === "string" ? message.content : "");
    } else {
      text += " " + options.keyHint("app.tools.expand", "to expand");
    }
    return new Text(text, options.outputPad, 0);
  });

  pi.on("before_agent_start", async (_event, ctx) => {
    early = undefined;
    let snap: Snapshot | undefined;
    try {
      snap = await snapshot(ctx.cwd);
    } catch {
      // agent_start retries the snapshot and reports the failure.
      return;
    }
    if (!snap) return;
    early = { snap, at: Date.now() };
    if (!lastEnd || lastEnd.toplevel !== snap.toplevel) return;
    try {
      const changes = await describeUserChanges(snap.toplevel, lastEnd.tree, snap.tree);
      if (!changes) return;
      return { message: { customType: USER_CHANGES_TYPE, display: true, ...changes } };
    } catch (err) {
      ctx.ui.notify(`pi-review: couldn't tell pi about your changes: ${String(err)}`, "warning");
    }
  });

  pi.on("agent_start", async (_event, ctx) => {
    start = undefined;
    try {
      // before_agent_start doesn't fire for every run (retries, compaction).
      start = early && Date.now() - early.at < 10_000 ? early.snap : await snapshot(ctx.cwd);
    } catch (err) {
      ctx.ui.notify(`pi-review: no start snapshot, bash changes won't show: ${String(err)}`, "warning");
    }
    early = undefined;
    if (!start) return;
    try {
      await foldUserEdits(start);
    } catch (err) {
      ctx.ui.notify(`pi-review: your edits since the last run may show as pi's: ${String(err)}`, "warning");
    }
  });

  pi.on("tool_call", (event, ctx) => {
    if (event.toolName !== "edit" && event.toolName !== "write") return;
    try {
      const target = (event.input as { path?: unknown }).path;
      if (typeof target !== "string") return;
      const repo = recordBaseline(resolveToAbsolute(target, ctx.cwd));
      if (repo) touched.set(repo.reviewDir, repo.toplevel);
    } catch (err) {
      ctx.ui.notify(`pi-review: no baseline recorded: ${String(err)}`, "warning");
    }
  });

  pi.on("agent_end", async (_event, ctx) => {
    if (start) {
      try {
        const end = await snapshot(start.toplevel);
        if (end && end.tree !== start.tree && (await recordChanges(start, end)) > 0) {
          touched.set(start.reviewDir, start.toplevel);
        }
        if (end) {
          fs.writeFileSync(path.join(end.reviewDir, "end-tree"), end.tree + "\n");
          lastEnd = end;
        }
      } catch (err) {
        ctx.ui.notify(`pi-review: bash changes not recorded: ${String(err)}`, "warning");
      }
      start = undefined;
    }
    for (const [dir, toplevel] of touched) {
      // the repo can be gone by now, e.g. a scratch repo deleted later in the same run
      if (!fs.existsSync(dir)) continue;
      try {
        fs.writeFileSync(path.join(dir, "last-run"), `${Date.now()}\n`);
      } catch (err) {
        ctx.ui.notify(`pi-review: ${String(err)}`, "warning");
      }
      syncRexCapsule(toplevel);
    }
    touched.clear();
  });
}

