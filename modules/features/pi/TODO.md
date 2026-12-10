# TODO

Review pi's changes like a stage (codex/cursor style). `<git dir>/pi-review/index`
already acts as one: it holds what you've accepted, and the worktree holds what pi
proposes. See `config/agent/extensions/pi-review.ts` and
`modules/features/nvim/nvim/lua/pi_review.lua`.

## see bash changes

Done: `pi-review.ts` snapshots the cwd's repo at `agent_start`/`agent_end` and gives
every file that changed in between a baseline. Created files go to `created`, deleted
ones to `deleted` (`<blob>\t<path>`), renames are a delete plus a create. Edits you
make between runs are folded into pending baselines with `git merge-file --ours`
(`foldUserEdits`), unless they touch or sit next to one of pi's hunks. Left:

- deleted files are recorded but nothing shows them. The picker should list them:
  accept drops the line from `deleted`, reject restores the blob.
- only the cwd's repo is snapshotted. Bash changes in another repo still skip review.
- your own edits made while pi runs get attributed to pi and land in review.
- `end-tree` is per repo, not per session: with two pi sessions in one repo, one
  session's mid-run edits can get folded in as yours.
- an edit adjacent to a pi hunk counts as a conflict (merge-file needs a line
  between), so it stays in the hunk. zed folds those too.
- if snapshots ever get slow: `core.fsmonitor` + `core.untrackedCache`. Measured
  2026-12-10: 33-61 ms in `~/.dotfiles`, about 190 ms in `projects/t3code`.

## tell pi what changed since its last turn

Pi works from what it remembers writing, not from the current files. Mainly for
rejections: pi writes X, you reject it, and next turn pi still assumes X is on disk
(edits around it, or an `edit` whose `oldText` contains X fails). Edits you make
after accepting matter less, since pi usually re-reads before editing, but this
keeps it from undoing them.

- `before_agent_start`: diff the last `agent_end` snapshot against the worktree and
  inject it as a message ("since your last turn, the user changed: ...").
- cap the size (a few hundred lines?) and send only `--stat` when it's over.

## hunk picker with bulk actions

fzf in a rex floating pane, like `pi-pick`. It works outside nvim and opens nvim only
to edit.

- list pending files/hunks from `GIT_INDEX_FILE=<review index> git diff`, with delta
  previews.
- `enter`: `nvim -n +<line> <file>` (`-n` avoids the swap prompt when the file is
  open elsewhere). Reload the list when nvim exits.
- accept hunk: `git apply --cached --unidiff-zero` into the review index.
- reject hunk: `git apply -R` on the worktree.
- accept file: `update-index --force-remove` (what `forget()` does).
- reject file: `checkout-index -f` from the review index, then forget it. Delete
  the file if it's listed in `created`.
- accept all / reject all. Confirm before reject all.
- picker hunks can be grouped differently from nvim's (`groups()` in
  `pi_review.lua`). Both read the same index, so the data stays consistent.

## hunks belong to the latest turn that touched them

The baseline stays "before pi's first edit". Only the label moves: if turn 2 edits
over a turn-1 hunk, it becomes a turn-2 hunk.

- at each `agent_end`, commit the worktree snapshot onto a private chain
  (`refs/pi-review/turns`: baseline -> turn 1 -> turn 2 ...).
- a hunk's turn is the newest commit `git blame` on that chain returns for its lines.
  Blame follows shifted lines, so nothing is tracked by hand.
- pure deletions have no lines to blame: use the adjacent line, or the newest turn
  that changed the file.
- gives the picker a "last turn" filter.
- untested idea.

## known hazards

- branch switch with hunks pending: the diff runs against the old branch's
  baselines, so the branch differences show up as pi hunks. No fix yet.
- committing with hunks pending leaves committed code in review. For now, don't.
  If it keeps happening: a `pre-commit` hook that warns when the review index has
  entries.

## cleanup

When the inbox empties, reset `refs/pi-review/turns` so the snapshots become
unreachable and `git gc` drops them.

## order

1. ~~delete nvim's pi sidebar and snacks lazygit~~ (done).
2. ~~snapshots + bash visibility~~ (done, minus showing deletions).
3. hunk picker.
4. tell pi about rejections.
5. turn chain, review capsule, rex tab/float toggle, in whatever order bites.

## later, maybe

- undo a turn: restore the `agent_start` snapshot for the files that turn changed.
