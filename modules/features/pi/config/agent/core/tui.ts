/**
 * lazy re-exports of @earendil-works/pi-tui components.
 *
 * pi-tui is provided by pi's runtime and isn't resolvable in
 * standalone test environments. lazy-loading via
 * require() defers resolution to first use — which only happens
 * inside renderCall/renderResult at runtime, never during
 * execute()-only tests.
 *
 * usage: import { getText, getContainer } from "@bds_pi/tui";
 *        return getText()("hello", 0, 0);
 */

let _piTui: any;
function tui() {
  if (!_piTui) {
    _piTui = require("@earendil-works/pi-tui");
  }
  return _piTui;
}

/** lazy Text constructor — call getText() to get the Text class, then instantiate */
export function getText(): new (text: string, paddingX: number, paddingY: number) => any {
  return tui().Text;
}

/** lazy Container constructor */
export function getContainer(): new (...args: any[]) => any {
  return tui().Container;
}

/** lazy Markdown constructor */
export function getMarkdown(): new (...args: any[]) => any {
  return tui().Markdown;
}

/** SGR 0 minus the background: intensity, italic, underline, blink, inverse, hidden, strike, fg. */
const RESET_EXCEPT_BG = "\x1b[22;23;24;25;27;28;29;39m";

/**
 * swap full resets for resets that leave the background alone.
 *
 * pi paints tool rows by opening a bg once at line start (`toolSuccessBg` etc.).
 * pi-tui's truncateToWidth closes a cut line with `\x1b[0m` before and after the
 * ellipsis, so the `…` and anything after it drew on the terminal bg.
 */
export function keepRowBackground(line: string) {
  return line.replaceAll("\x1b[0m", RESET_EXCEPT_BG);
}

/** lazy ANSI-aware single-line truncation that keeps the row background (see keepRowBackground) */
export function getTruncateToWidth(): (
  text: string,
  maxWidth: number,
  ellipsis?: string,
) => string {
  return (text, maxWidth, ellipsis) =>
    keepRowBackground(tui().truncateToWidth(text, maxWidth, ellipsis));
}
