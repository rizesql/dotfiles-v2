/**
 * codemode renderer — pi's own codemode tool, drawn with box-format chrome.
 *
 * pi loads `builtin:codemode` as a replaceable extension: when another extension
 * registers a tool named `codemode`, the built-in is left out (resource-loader.js,
 * docs/sdk.md "InlineExtension"). so this runs pi's real factory against a proxied
 * ExtensionAPI and only swaps renderCall/renderResult on the definition it
 * registers. execution, settings (`codemode.mode`, `inlineBudget`), the store and
 * nested-call tracking stay pi's.
 *
 * the stock renderer builds rows from Container/Spacer/Text, so codemode rows had
 * no lifecycle marker or `│ … ╰────` frame and looked unlike every other tool.
 */

import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { createCodemodeExtension, highlightCode } from "@earendil-works/pi-coding-agent";
import type { CodemodeToolDetails } from "@earendil-works/pi-coding-agent";
import { getCapabilities, Image, Text, type Component } from "@earendil-works/pi-tui";
import type { Excerpt } from "#core/show.ts";
import { boxRendererWindowed, renderLifecycleCall, type BoxBlock } from "#core/box-format.ts";

const COLLAPSED_SCRIPT_LINES = 6;

const COLLAPSED_EXCERPTS: Excerpt[] = [
  { focus: "head" as const, context: 3 },
  { focus: "tail" as const, context: 5 },
];

/** pi prefixes successful and failed script results with this; renderCall already says it ran. */
const SCRIPT_HEADER = /^Script (completed|failed)\nWall time [\d.]+ seconds\nOutput:\n$/;

/** box-format measures tabs as 4 cells, pi-tui's Text wraps by its own rule; spaces agree with both. */
const detab = (s: string) => s.replace(/\t/g, "    ");

type NestedCall = CodemodeToolDetails["calls"][number];

// --- chart previews ---
//
// mpl_render writes PNGs under CHART_ROOT and scripts return the path. a script that
// calls image() would put the PNG into the model's context too, and image input breaks
// sessions on this setup, so the renderer reads the file itself: the user sees the
// chart, the model only ever sees the path.

const CHART_ROOT = path.join(os.homedir(), ".pi", "agent", "work", "charts");
/** candidate paths in script output; chartPaths() resolves each and keeps only those under CHART_ROOT. */
const CHART_PATH_RE = /[^\s"'`]*\.pi\/agent\/work\/charts\/[^\s"'`]+\.png/g;
/** a chart at scale 4 is ~1 MB; anything far past that is not ours. */
const CHART_MAX_BYTES = 8 * 1024 * 1024;
const CHART_WIDTH_CELLS = 60;
const MAX_CHARTS_PER_RESULT = 4;

/**
 * Image components by path. reusing one keeps its kitty image id across re-renders,
 * so a redraw replaces the picture instead of stacking a new one. chart files are
 * timestamped and never rewritten, so the path alone is a safe key.
 */
const chartImages = new Map<string, Image>();

function chartPaths(output: string) {
  const seen = new Set<string>();
  for (const match of output.match(CHART_PATH_RE) ?? []) {
    const resolved = path.resolve(match.startsWith("~") ? path.join(os.homedir(), match.slice(1)) : match);
    // only files mpl_render could have written; a script printing other paths gets no file reads.
    if (resolved.startsWith(CHART_ROOT + path.sep)) seen.add(resolved);
    if (seen.size >= MAX_CHARTS_PER_RESULT) break;
  }
  return [...seen];
}

function chartImage(file: string, theme: any) {
  const cached = chartImages.get(file);
  if (cached) return cached;
  try {
    if (fs.statSync(file).size > CHART_MAX_BYTES) return undefined;
    const image = new Image(
      fs.readFileSync(file).toString("base64"),
      "image/png",
      { fallbackColor: (s: string) => theme.fg("dim", s) },
      { maxWidthCells: CHART_WIDTH_CELLS, filename: path.basename(file) },
    );
    if (chartImages.size >= 32) chartImages.delete(chartImages.keys().next().value!);
    chartImages.set(file, image);
    return image;
  } catch {
    return undefined; // deleted or unreadable: the path stays visible in the output text
  }
}

/**
 * draws chart images inside the box, above its `╰────` footer, behind the same
 * `│ ` gutter. kitty's placement sequence is zero-width and the rest of an image's
 * rows are blank, so the gutter prefix and the host's bg padding both stay intact.
 */
function withCharts(box: Component, images: Image[]): Component {
  const gutter = `\x1b[2m│\x1b[22m `;
  return {
    render(width: number) {
      const lines = box.render(width);
      const footer = lines.findLastIndex((l) => l.replace(/\x1b\[[0-9;]*m/g, "").startsWith("╰"));
      const at = footer === -1 ? lines.length : footer;
      const rows: string[] = [];
      for (const image of images) {
        rows.push(gutter);
        for (const row of image.render(Math.max(1, width - 2))) rows.push(gutter + row);
      }
      return [...lines.slice(0, at), ...rows, ...lines.slice(at)];
    },
    invalidate() {
      box.invalidate();
      for (const image of images) image.invalidate?.();
    },
  };
}

function formatDuration(ms: number | undefined) {
  if (ms === undefined) return "";
  return ms < 1000 ? `${Math.round(ms)}ms` : `${(ms / 1000).toFixed(1)}s`;
}

function statusIcon(call: NestedCall, theme: any) {
  switch (call.status) {
    case "running":
      return theme.fg("warning", "…");
    case "ok":
      return theme.fg("success", "✓");
    case "error":
      return theme.fg("error", "✕");
    case "cancelled":
      return theme.fg("muted", "⊘");
  }
}

/** one row per nested call; failures keep their first error line so collapsed rows still say why. */
function callLine(call: NestedCall, theme: any, expanded: boolean) {
  let line = `${statusIcon(call, theme)} ${theme.fg("toolTitle", call.name)}`;
  if (call.args) line += ` ${theme.fg("muted", detab(call.args).replace(/\n/g, " "))}`;
  const duration = formatDuration(call.durationMs);
  if (duration) line += ` ${theme.fg("dim", duration)}`;
  if (call.cost) line += ` ${theme.fg("dim", `$${call.cost >= 0.01 ? call.cost.toFixed(2) : call.cost.toPrecision(2)}`)}`;
  if (call.error) {
    const error = expanded ? call.error : (call.error.split("\n")[0] ?? "");
    line += ` ${theme.fg("error", detab(error))}`;
  }
  return line;
}

const renderers = {
  renderCall(args: any, theme: any, context: any) {
    const code = typeof args?.code === "string" ? args.code.replace(/\r/g, "").trimEnd() : "";
    const title = theme.fg("toolTitle", theme.bold("codemode"));
    if (!code) {
      return renderLifecycleCall(new Text(title, 0, 0), theme, context);
    }

    const highlighted = highlightCode(detab(code), "javascript");
    const shown = context.expanded ? highlighted : highlighted.slice(0, COLLAPSED_SCRIPT_LINES);
    const hidden = highlighted.length - shown.length;
    const rows = [title, ...shown];
    if (hidden > 0) rows.push(theme.fg("muted", `… ${hidden} more lines`));

    return renderLifecycleCall(new Text(rows.join("\n"), 0, 0), theme, context);
  },

  renderResult(result: any, { expanded, isPartial }: any, theme: any, context: any) {
    const details: CodemodeToolDetails | undefined = result.details;
    const calls = details?.calls ?? [];

    const [first, ...rest] = result.content ?? [];
    const body = first?.type === "text" && SCRIPT_HEADER.test(first.text) ? rest : (result.content ?? []);
    const output = isPartial
      ? ""
      : body
        .filter((c: any) => c?.type === "text")
        .map((c: any) => c.text)
        .join("\n")
        .trim();

    const blocks: BoxBlock[] = [];
    if (calls.length > 0) {
      blocks.push({
        lines: calls.map((call) => ({ text: callLine(call, theme, expanded), highlight: true })),
      });
    }
    if (output) {
      const color = context.isError ? "error" : "toolOutput";
      blocks.push({
        lines: detab(output)
          .split("\n")
          .map((line) => ({ text: theme.fg(color, line), highlight: true })),
      });
    }

    if (blocks.length === 0) {
      // still running with no nested calls yet: the call row's pulsing marker says enough.
      if (isPartial) return { render: () => [], invalidate() { } };
      blocks.push({ lines: [{ text: theme.fg("dim", "(no output)"), highlight: true }] });
    }

    const notices = !expanded && details?.fullOutputPath ? [`full output: ${details.fullOutputPath}`] : undefined;

    const box = boxRendererWindowed(
      () => [{ blocks }],
      { collapsed: { excerpts: COLLAPSED_EXCERPTS }, expanded: {} },
      notices,
      expanded,
    );

    const images =
      output && context.showImages !== false && getCapabilities().images
        ? chartPaths(output).flatMap((file) => chartImage(file, theme) ?? [])
        : [];

    return images.length > 0 ? withCharts(box, images) : box;
  },
};

export default function codemodeRendererExtension(pi: ExtensionAPI) {
  const proxied = new Proxy(pi, {
    get(target, prop, receiver) {
      if (prop === "registerTool") {
        return (definition: any) => target.registerTool({ ...definition, ...renderers });
      }
      const value = Reflect.get(target, prop, receiver);
      return typeof value === "function" ? value.bind(target) : value;
    },
  });

  createCodemodeExtension()(proxied);
}
