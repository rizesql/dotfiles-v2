/**
 * Redacted<T> — branded wrapper that prevents accidental logging/serialization.
 *
 * Vendored from cloudflare-agent/packages/redacted (MIT), minus the unwrap
 * operation: webfetch only stores redacted urls in error tags and never reads
 * them back, so the wrapped value is unreachable by design.
 *
 * Usage:
 *   const secret = Redacted.make("api-key-123");
 *   String(secret);          // "<redacted>"
 *   JSON.stringify(secret);  // '"<redacted>"'
 */
declare const redactedBrand: unique symbol;

/** A sensitive value wrapper with safe string, JSON, and inspect projections. */
export interface Redacted<A> {
  readonly [redactedBrand]?: A;
  toString(): string;
  toJSON(): string;
}

const proto = {
  toString() {
    return "<redacted>";
  },
  toJSON() {
    return "<redacted>";
  },
  [Symbol.for("nodejs.util.inspect.custom")]() {
    return "<redacted>";
  },
};

function makeRedacted<A>(_value: A): Redacted<A> {
  return Object.create(proto) as Redacted<A>;
}

/** Constructor for Redacted values. */
export const Redacted = {
  make: makeRedacted,
} as const;
