// pi's sessions for a directory, the way `pi --resume` lists them: newest
// activity first, titled by the session's /name or its first message. Titles
// come from pi's own SessionManager rather than a second parser of the .jsonl
// format. Rex's pi picker (pi-pick, modules/features/pi/default.nix) uses it.
//
// usage:
//   pi-sessions <cwd> [limit]                JSON
//   pi-sessions --tsv [--open ids] <cwd>     one line per session for fzf:
//                                            id, file, display, title
//   pi-sessions preview <file>               the conversation, for fzf's preview
import { readFileSync } from "node:fs";
import { parseSessionEntries, SessionManager } from "@earendil-works/pi-coding-agent";

const DIM = "\x1b[2m";
const GREEN = "\x1b[32m";
const RESET = "\x1b[0m";

function ago(date) {
  const s = Math.max(0, (Date.now() - date.getTime()) / 1000);
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.floor(s / 60)}m ago`;
  if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
  return `${Math.floor(s / 86400)}d ago`;
}

const oneLine = (s) => s.replace(/\s+/g, " ").trim();

function textOf(message) {
  if (typeof message.content === "string") return message.content;
  if (!Array.isArray(message.content)) return "";
  return message.content
    .filter((part) => part?.type === "text" && typeof part.text === "string")
    .map((part) => part.text)
    .join("\n");
}

// the last messages of a session, oldest first; fzf's preview follows the
// end, so the latest exchange is what shows.
function preview(file) {
  const entries = parseSessionEntries(readFileSync(file, "utf8"));
  const lines = [];
  for (const entry of entries) {
    if (entry.type !== "message") continue;
    const { role } = entry.message ?? {};
    if (role !== "user" && role !== "assistant") continue;
    const text = textOf(entry.message).trim();
    if (!text) continue;
    const body = text.length > 1200 ? `${text.slice(0, 1200)}…` : text;
    lines.push(role === "user" ? `${GREEN}› ${oneLine(body)}${RESET}` : body, "");
  }
  process.stdout.write(lines.slice(-120).join("\n"));
}

async function list(cwd) {
  const sessions = await SessionManager.list(cwd);
  sessions.sort((a, b) => b.modified.getTime() - a.modified.getTime());
  return sessions;
}

const args = process.argv.slice(2);

if (args[0] === "preview") {
  preview(args[1]);
} else if (args[0] === "--tsv") {
  let rest = args.slice(1);
  let open = new Set();
  if (rest[0] === "--open") {
    open = new Set((rest[1] ?? "").split(",").filter(Boolean));
    rest = rest.slice(2);
  }
  const out = [];
  for (const s of await list(rest[0] ?? process.cwd())) {
    const title = oneLine(s.name ?? s.firstMessage).slice(0, 160);
    const mark = open.has(s.id) ? `${GREEN}●${RESET} ` : "  ";
    // age and size first, at a fixed width: fzf cuts the end of long rows.
    const meta = `${DIM}${ago(s.modified).padEnd(9)}${String(s.messageCount).padStart(4)} msgs${RESET}`;
    out.push([s.id, s.path, `${meta}  ${mark}${title}`, title].join("\t"));
  }
  process.stdout.write(out.join("\n") + "\n");
} else {
  const [cwd = process.cwd(), limitArg = "50"] = args;
  const limit = Number.parseInt(limitArg, 10) || 50;
  const out = (await list(cwd)).slice(0, limit).map((s) => ({
    id: s.id,
    title: oneLine(s.name ?? s.firstMessage).slice(0, 120),
    ago: ago(s.modified),
    messages: s.messageCount,
  }));
  process.stdout.write(JSON.stringify(out));
}
