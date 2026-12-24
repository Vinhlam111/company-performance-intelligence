import type { Insight, Row } from "./api";
import { DEMO } from "./demo";
import { NA } from "./format";

export function Status({ error, hidden }: { error?: string; hidden?: boolean }) {
  if (hidden) return null;
  return error
    ? <p className="error" role="alert">Could not load this data: {error}. {DEMO ? "Reload the page to try again." : "Check that the API is running, then reload."}</p>
    : <p className="note" role="status">Loading</p>;
}

const TONE: Record<Insight["tone"], [string, string]> = {
  positive: ["▲", "Favorable"], caution: ["!", "Watch"], negative: ["▼", "Unfavorable"], neutral: ["●", "Note"],
};

export function Findings({ items }: { items: Insight[] }) {
  return (
    <ul className="findings">
      {items.map((f) => (
        <li key={f.headline}>
          <span className={`tone ${f.tone}`}><i aria-hidden>{TONE[f.tone][0]}</i>{TONE[f.tone][1]}</span>
          <div><b>{f.headline}</b><p>{f.evidence}</p></div>
        </li>
      ))}
    </ul>
  );
}

/** Generic table. A "Filing" cell of the form "10-K|https://…" becomes a link to the SEC document. */
export function DataTable({ rows, raw }: { rows: Row[]; raw?: boolean }) {
  if (!rows.length) return null;
  const columns = Object.keys(rows[0]);
  const right = (c: string) => rows.some((r) => typeof r[c] === "number") || c === "Value";
  const show = (v: Row[string]) => v === null ? NA : typeof v === "number" && !raw ? v.toLocaleString("en-US") : String(v);
  return (
    <div className="scroll">
      <table>
        <thead><tr>{columns.map((c) => <th key={c} className={right(c) ? "r" : ""}>{c}</th>)}</tr></thead>
        <tbody>
          {rows.map((r, i) => (
            <tr key={i}>{columns.map((c) => {
              const v = r[c];
              const link = c === "Filing" && typeof v === "string" ? v.split("|") : null;
              return <td key={c} className={right(c) ? "r" : ""}>
                {link?.[1]?.startsWith("https://www.sec.gov/") ? <a href={link[1]} target="_blank" rel="noreferrer">{link[0]}</a> : show(v)}
              </td>;
            })}</tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
