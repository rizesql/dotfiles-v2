// claude-usage: what claude.ai/settings/usage shows, live, for each account: the
// session (5-hour) and weekly windows, plus any per-model weekly limit. Rex opens it
// in a float (modules/features/rex/config/rizesql/usage.lua, ctrl+space u).
//
// usage:
//   claude-usage                  draw it, refresh every minute; r refreshes, q quits
//   claude-usage login <account>  sign an account in, once (opens the browser)
//
// The data comes from api.anthropic.com/api/oauth/usage, the endpoint the web page
// and Claude Code's /usage read. It needs the `user:profile` scope. The long-lived
// tokens `claude-token` hands Claude Code (default.nix) don't have it, so each account
// gets a normal Claude Code login of its own, kept apart in
// ~/.config/claude-usage/<account>. Claude Code files such a login in the keychain as
// `Claude Code-credentials-<sha256(dir)[:8]>` (its `C8`), so the plain
// `Claude Code-credentials` entry is never touched. The login isn't used for anything
// else, so this refreshes its token itself, rotating the refresh token in place.
import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

// Order is the display order. Keep the names in step with `claude-token`.
const ACCOUNTS = ["personal", "work"];
const REFRESH_MS = 60_000;
// Claude Code's OAuth client and token endpoint (its `gn()` config, prod).
const CLIENT_ID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e";
const TOKEN_URL = "https://platform.claude.com/v1/oauth/token";
const USAGE_URL = "https://api.anthropic.com/api/oauth/usage";
const SECURITY = "/usr/bin/security";
// Unwrapped claude from nix: the wrapper on PATH forces the long-lived token.
const CLAUDE = process.env.CLAUDE_USAGE_CLAUDE || "claude";

const user = process.env.USER || os.userInfo().username;
const configDir = (account) => path.join(os.homedir(), ".config", "claude-usage", account);
const service = (account) =>
  `Claude Code-credentials-${createHash("sha256").update(configDir(account).normalize("NFC")).digest("hex").slice(0, 8)}`;

// --- credentials ----------------------------------------------------------------

function readCreds(account) {
  try {
    const raw = execFileSync(SECURITY, ["find-generic-password", "-a", user, "-w", "-s", service(account)], {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "ignore"],
    });
    return JSON.parse(raw);
  } catch {
    return undefined;
  }
}

/** `-X` takes hex, and `-i` reads the command from stdin: the token never shows in argv. */
function writeCreds(account, creds) {
  const hex = Buffer.from(JSON.stringify(creds), "utf8").toString("hex");
  const res = spawnSync(SECURITY, ["-i"], {
    input: `add-generic-password -U -a "${user}" -s "${service(account)}" -X ${hex}\n`,
    encoding: "utf8",
  });
  if (res.status !== 0) throw new Error(`keychain write failed: ${res.stderr.trim()}`);
}

async function refresh(account, creds) {
  const oauth = creds.claudeAiOauth;
  const res = await fetch(TOKEN_URL, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      grant_type: "refresh_token",
      refresh_token: oauth.refreshToken,
      client_id: CLIENT_ID,
      scope: (oauth.scopes ?? []).join(" "),
    }),
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) {
    const body = await res.text().catch(() => "");
    // invalid_grant: the refresh token is dead, only a new login helps
    throw new Error(res.status === 400 || res.status === 401 ? `login expired (${body.slice(0, 80)})` : `refresh ${res.status}`);
  }
  const t = await res.json();
  const next = {
    ...creds,
    claudeAiOauth: {
      ...oauth,
      accessToken: t.access_token,
      refreshToken: t.refresh_token ?? oauth.refreshToken,
      expiresAt: Date.now() + (t.expires_in ?? 3600) * 1000,
      scopes: t.scope ? t.scope.split(" ") : oauth.scopes,
    },
  };
  writeCreds(account, next);
  return next;
}

async function accessToken(account) {
  let creds = readCreds(account);
  if (!creds?.claudeAiOauth?.accessToken) return { error: "login", hint: `claude-usage login ${account}` };
  if (!creds.claudeAiOauth.scopes?.includes("user:profile")) return { error: "no user:profile scope", hint: `claude-usage login ${account}` };
  if ((creds.claudeAiOauth.expiresAt ?? 0) - Date.now() < 5 * 60_000) creds = await refresh(account, creds);
  return { token: creds.claudeAiOauth.accessToken, plan: creds.claudeAiOauth.subscriptionType };
}

async function fetchUsage(account) {
  try {
    const auth = await accessToken(account);
    if (auth.error) return auth;
    const res = await fetch(USAGE_URL, {
      headers: { authorization: `Bearer ${auth.token}`, "anthropic-beta": "oauth-2025-04-20" },
      signal: AbortSignal.timeout(15_000),
    });
    if (res.status === 429) return { error: "rate limited, retrying next minute" };
    if (!res.ok) return { error: `usage ${res.status}` };
    return { plan: auth.plan, usage: await res.json() };
  } catch (err) {
    return { error: err.message };
  }
}

// --- drawing --------------------------------------------------------------------

const ESC = "\x1b[";
const dim = (s) => `${ESC}2m${s}${ESC}22m`;
const bold = (s) => `${ESC}1m${s}${ESC}22m`;
const color = (pct, s) => `${ESC}${pct >= 95 ? "31" : pct >= 80 ? "33" : "32"}m${s}${ESC}39m`;

function bar(pct, width) {
  const full = Math.round((Math.min(Math.max(pct, 0), 100) / 100) * width);
  return color(pct, "█".repeat(full)) + dim("░".repeat(width - full));
}

function until(iso) {
  if (!iso) return "";
  const ms = new Date(iso).getTime() - Date.now();
  if (ms <= 0) return "resets now";
  const m = Math.round(ms / 60_000);
  if (m < 60) return `resets in ${m}m`;
  if (m < 24 * 60) return `resets in ${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}m`;
  const d = new Date(iso);
  const day = d.toLocaleDateString("en-GB", { weekday: "short" });
  return `resets ${day} ${d.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" })}`;
}

/** the windows the web page shows, in its order; per-model ones only when set. */
function windows(usage) {
  const out = [];
  if (usage.five_hour) out.push(["session", usage.five_hour]);
  if (usage.seven_day) out.push(["weekly", usage.seven_day]);
  for (const [key, w] of Object.entries(usage)) {
    if (!w || typeof w !== "object" || w.utilization == null || !key.startsWith("seven_day_")) continue;
    out.push([`weekly ${key.slice("seven_day_".length).replace(/_/g, " ")}`, w]);
  }
  for (const m of usage.model_scoped ?? []) if (m?.utilization != null) out.push([`weekly ${m.display_name.toLowerCase()}`, m]);
  return out;
}

let state = { results: {}, updatedAt: 0, loading: true };

function draw() {
  const cols = process.stdout.columns || 80;
  const barWidth = Math.max(8, Math.min(30, cols - 52));
  const lines = ["", `  ${bold("claude usage")}`, ""];
  for (const account of ACCOUNTS) {
    const r = state.results[account];
    const head = `  ${bold(account.padEnd(9))}`;
    if (!r) {
      lines.push(`${head}${dim("…")}`, "");
      continue;
    }
    if (r.error) {
      lines.push(`${head}${color(100, r.error)}${r.hint ? dim(`  · ${r.hint}`) : ""}`, "");
      continue;
    }
    const rows = windows(r.usage);
    if (rows.length === 0) lines.push(`${head}${dim("no limits reported")}`);
    rows.forEach(([name, w], i) => {
      const pct = Math.round(w.utilization ?? 0);
      const label = (i === 0 ? head : "  " + " ".repeat(9)) + name.padEnd(15);
      lines.push(`${label}${bar(pct, barWidth)} ${color(pct, `${String(pct).padStart(3)}%`)}  ${dim(until(w.resets_at))}`);
    });
    if (r.plan) lines.push(`  ${" ".repeat(9)}${dim(r.plan)}`);
    lines.push("");
  }
  const age = state.updatedAt ? `${Math.round((Date.now() - state.updatedAt) / 1000)}s ago` : "…";
  lines.push(dim(`  ${state.loading ? "updating…" : `updated ${age}`} · r refresh · q close`));
  process.stdout.write(`${ESC}H${ESC}2J${lines.join("\n")}`);
}

async function update() {
  state.loading = true;
  draw();
  const results = await Promise.all(ACCOUNTS.map(fetchUsage));
  ACCOUNTS.forEach((a, i) => (state.results[a] = results[i]));
  state.updatedAt = Date.now();
  state.loading = false;
  draw();
}

function watch() {
  const restore = () => process.stdout.write(`${ESC}?25h${ESC}?1049l`);
  process.stdout.write(`${ESC}?1049h${ESC}?25l`);
  process.on("exit", restore);
  process.stdout.on("resize", draw);
  process.stdin.setRawMode?.(true);
  process.stdin.resume();
  process.stdin.on("data", (key) => {
    const k = key.toString();
    if (k === "q" || k === "\x1b" || k === "\x03") process.exit(0);
    if (k === "r" && !state.loading) update();
  });
  update();
  setInterval(() => !state.loading && update(), REFRESH_MS);
  // the age in the footer
  setInterval(() => !state.loading && draw(), 10_000);
}

function login(account) {
  if (!ACCOUNTS.includes(account)) {
    console.error(`usage: claude-usage login <${ACCOUNTS.join("|")}>`);
    process.exit(2);
  }
  const dir = configDir(account);
  fs.mkdirSync(dir, { recursive: true });
  const env = { ...process.env, CLAUDE_CONFIG_DIR: dir, CLAUDE_SECURESTORAGE_CONFIG_DIR: dir };
  // set, it would win over the login being made
  delete env.CLAUDE_CODE_OAUTH_TOKEN;
  console.log(`signing in "${account}": pick that account in the browser.`);
  const res = spawnSync(CLAUDE, ["auth", "login", "--claudeai"], { env, stdio: "inherit" });
  if (res.status !== 0) process.exit(res.status ?? 1);
  const creds = readCreds(account);
  if (!creds?.claudeAiOauth) {
    console.error(`no keychain entry "${service(account)}" after login; claude may name it differently now.`);
    process.exit(1);
  }
  console.log(`ok: ${creds.claudeAiOauth.subscriptionType ?? "?"} plan, scopes ${creds.claudeAiOauth.scopes?.join(" ")}`);
}

const [cmd, arg] = process.argv.slice(2);
if (cmd === "login") login(arg);
else if (cmd === undefined) watch();
else {
  console.error("usage: claude-usage [login <account>]");
  process.exit(2);
}
