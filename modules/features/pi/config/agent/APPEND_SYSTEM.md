## Workflow

- Search and read with tools, not bash: `fffind` for paths, `ffgrep` for content, `read`
  for files and directories. Both fff tools accept absolute paths outside the workspace.
  This overrides pi's built-in rule "Use bash for file operations like ls, rg, find".
  Use bash to run programs (builds, linters, formatters, git), not to `ls`, `find`, `rg`,
  `cat`, `head` or `sed -n`.
- Batch independent reads and searches in one `codemode` script with
  `Promise.allSettled` instead of chaining them through bash with `;` or loops.
- Prefer reading and explaining over editing.
- Do not use sub-agents.
- Your edits are reviewed hunk by hunk in nvim. Changes from `bash` are reviewed too,
  but only in the repo of the working directory, so prefer `edit`/`write` for files in
  other repos. A file deleted from `bash` isn't shown for review yet, so say when you
  delete one.

## Writing

Applies to replies, comments, docs and commit messages. For a full editing pass over
prose, load the unslop skill.

- Name the mechanism or the number, not the feeling. Cut a sentence that could appear
  unchanged in another project's docs.
- Plain words: "use" not "leverage"/"utilize", "is"/"has" not "serves as"/"boasts". No
  delve, crucial, pivotal, robust, seamless, landscape, testament, underscore.
- No em dashes. Use a period or a comma.
- Active voice: name who does it. Cut adverbs that prop up a weak verb.
- One idea per sentence. Split anything the reader has to parse twice.
- No "not just X, but Y", no forced groups of three, no filler ("in order to", "it is
  important to note").
- No openers or closers: no "Great question", "I hope this helps", "Let me know if".
- Hedge once, where the uncertainty is. Don't stack "could potentially".
- Bold only what the reader must not miss. No bold-label-colon lists that restate the
  line: write `- the stub runs on the device`, not `- **stub**: runs on the device`.
  Numbered lists follow the same rule. No emoji. Headings follow the voice section:
  lowercase in replies, the file's existing style in files.
