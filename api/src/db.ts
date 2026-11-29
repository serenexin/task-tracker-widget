// Database connection. Same code locally under Deno (unix socket via PG* env) and in the cloud
// as a Neon Function on Node (DATABASE_URL, injected by Neon).
import postgres from "postgres";

// The tagged-template client; typed loosely so nested fragments and transactions stay simple.
// deno-lint-ignore no-explicit-any
export type Sql = any;

const types = {
  // ids and counts as plain numbers, dates and times as strings: flat JSON an agent can read.
  int8: { to: 20, from: [20], serialize: (x: number) => String(x), parse: (x: string) => Number(x) },
  date: { to: 1082, from: [1082], serialize: (x: string) => x, parse: (x: string) => x },
  time: { to: 1083, from: [1083], serialize: (x: string) => x, parse: (x: string) => x.slice(0, 5) },
};

export function connect(url?: string): Sql {
  const opts = { max: 5, idle_timeout: 20, prepare: false, onnotice: () => {}, types };
  if (url) return postgres(url, opts as any);
  // Local dev: PGHOST is a socket directory; postgres.js wants the socket file itself as `path`.
  const host = env("PGHOST") ?? "";
  if (host.startsWith("/")) {
    const port = env("PGPORT") ?? "5432";
    return postgres({ ...opts, path: `${host}/.s.PGSQL.${port}` } as any);
  }
  return postgres(opts as any);
}

/** Reads an environment variable under Deno or Node. */
export function env(name: string): string | undefined {
  // deno-lint-ignore no-explicit-any
  const g = globalThis as any;
  return g.Deno ? g.Deno.env.get(name) : g.process?.env?.[name];
}

export function databaseUrlFromEnv(): string | undefined {
  return env("DATABASE_URL");
}
