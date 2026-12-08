/**
 * webfetch tool — fetch one public URL as markdown, text, html, or an image.
 *
 * vendored from https://github.com/dmmulroy/pi-web-tools (MIT) into
 * core/webfetch. only the fetch tool is registered: websearch needs an
 * exa/parallel endpoint and google_search already covers search.
 */

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { createWebFetchTool } from "#core/webfetch/index.ts";

export default function webfetchExtension(pi: ExtensionAPI) {
  pi.registerTool(createWebFetchTool());
}
