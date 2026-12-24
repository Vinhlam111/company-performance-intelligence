/** Static demo: answers the dashboard's API paths from files written by scripts/export_demo.py. */
import type { Row } from "./api";

export const DEMO = import.meta.env.MODE === "demo";

const files = new Map<string, Promise<unknown>>();
function file<T>(name: string): Promise<T> {
  let pending = files.get(name);
  if (!pending) {
    pending = fetch(`./data/${name}.json`).then((r) => {
      if (!r.ok) throw new Error(`The demo file ${name} is missing`);
      return r.json();
    });
    pending.catch(() => files.delete(name));      // allow another try
    files.set(name, pending);
  }
  return pending as Promise<T>;
}

export async function answer(path: string): Promise<unknown> {
  const url = new URL(path, "http://demo");
  const [, , head, id, what] = url.pathname.split("/");
  const q = url.searchParams;
  if (head === "queries") {
    const library = await file<{ list: unknown; results: Record<string, Row[]> }>("queries");
    return id ? library.results[id] : library.list;
  }
  if (head === "compare") {
    const wanted = q.getAll("tickers");
    const all = await file<{ series: Row[]; snapshots: Record<string, Row[]> }>("compare");
    const snapshot = all.snapshots[[...wanted].sort().join("-")];
    if (!snapshot) throw new Error("This selection is not part of the demo");
    return { series: all.series.filter((r) => wanted.includes(String(r.ticker))), snapshot };
  }
  if (head !== "companies" || !id) return file(head);
  const company = await file<Record<string, unknown> & { sources: Record<string, Row[]> }>(id);
  if (what === "insights") return company.insights;
  if (what === "sources") return company.sources[[q.get("fiscal_year"), q.get("fiscal_quarter")].filter(Boolean).join("-")] ?? [];
  return company[`${what}-${q.get("basis") ?? "annual"}`];
}
