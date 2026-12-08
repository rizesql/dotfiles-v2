// html-to-text, turndown and turndown-plugin-gfm ship no typings. these cover
// only what html.ts calls, so @types/* packages aren't needed.

declare module "html-to-text" {
  export function convert(html: string, options?: unknown): string;
  export function compile(options?: unknown): (html: string) => string;
}

declare module "turndown" {
  export default class TurndownService {
    constructor(options?: Record<string, unknown>);
    use(plugin: unknown): this;
    turndown(html: string): string;
  }
}

declare module "turndown-plugin-gfm" {
  export const gfm: (service: unknown) => void;
}
