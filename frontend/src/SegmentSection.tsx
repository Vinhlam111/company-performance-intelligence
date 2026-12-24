import { useApi, useUrlState, type Basis, type Row, type Segments } from "./api";
import { Chart } from "./charts";
import { day, money, pct, signed } from "./format";
import { Findings, Status } from "./ui";

const KINDS: [string, string][] = [["business", "Business segments"], ["product", "Products and services"], ["geographic", "Regions"]];
const COLORS = ["var(--s1)", "var(--s2)", "var(--s3)", "var(--s4)", "var(--s5)"];
const change = (v: unknown, unit: "%" | " pp") => typeof v === "number" ? signed(v, unit) : "n/a";
const at = (r: Row) => Number(r.fiscal_year) * 4 + Number(r.fiscal_quarter);

interface Period { at: number; year: number; quarter: number; parts: Row[]; ids: string; regrouped: boolean }

function periodsOf(rows: Row[]): Period[] {
  const found = new Map<number, Row[]>();
  for (const r of rows) found.set(at(r), [...(found.get(at(r)) ?? []), r]);
  return [...found].sort(([a], [b]) => a - b).map(([key, parts]) => ({
    at: key, year: Number(parts[0].fiscal_year), quarter: Number(parts[0].fiscal_quarter), parts,
    ids: parts.map((p) => p.segment_id).sort().join(), regrouped: parts[0].comparison === "regrouped",
  }));
}

/** Can a line join these neighbouring periods, or did the company regroup its parts in between? */
function joins(a: Period, b: Period, basis: Basis) {
  if (basis === "annual") return b.year === a.year + 1 && !b.regrouped;
  if (b.at !== a.at + 1 || a.ids !== b.ids) return false;
  return a.year === b.year ? a.regrouped === b.regrouped : !b.regrouped;
}

/** Where revenue comes from: one breakdown for one period, and its largest parts over time. */
export function SegmentSection({ ticker, basis, year, quarter }: { ticker: string; basis: Basis; year: number; quarter: number }) {
  const { data, error, loading } = useApi<Segments>(`/api/companies/${ticker}/segments?basis=${basis}`);
  const [wanted, setKind] = useUrlState("split", "business");
  if (error) return <Status error={error} />;
  if (!data) return <Status />;
  if (!data.rows.length) return null;

  const now = year * 4 + quarter;
  const name = basis === "annual" ? `fiscal ${year}` : `Q${quarter} of fiscal ${year}`;
  // Offer only the splits reported for this period; some companies give regions once a year.
  const kinds = KINDS.filter(([k]) => data.rows.some((r) => r.segment_type === k && at(r) === now));
  const kind = kinds.some(([k]) => k === wanted) ? wanted : kinds[0]?.[0];
  const all = periodsOf(data.rows.filter((r) => r.segment_type === kind));
  const here = all.findIndex((p) => p.at === now);
  const parts = all[here]?.parts ?? [];
  const findings = data.insights.filter((i) => i.segment_type === kind && i.fiscal_year === year && i.fiscal_quarter === quarter);
  const first = parts[0];
  const profit = parts.find((p) => p.profit_basis)?.profit_basis;
  const unallocated = Number(first?.unallocated_revenue ?? 0);

  // Draw only the run of comparable periods around the selected one, at most five years.
  let from = here, until = here;
  while (from > 0 && joins(all[from - 1], all[from], basis)) from--;
  while (until >= 0 && until < all.length - 1 && joins(all[until], all[until + 1], basis)) until++;
  const cut = from > 0 || until < all.length - 1;
  const run = here < 0 ? [] : all.slice(basis === "annual" ? from : Math.max(from, Math.min(here, until - 19)), until + 1);
  const label = (p: { year: number; quarter: number }) => basis === "annual" ? `FY${p.year}` : `Q${p.quarter} ’${String(p.year).slice(2)}`;
  const top = parts.slice(0, COLORS.length);
  const trend = run.map((p) => {
    const row: Row = { label: label(p) };
    for (const t of top) row[`p${t.segment_id}`] = p.parts.find((r) => r.segment_id === t.segment_id)?.revenue ?? null;
    return row;
  });

  return (
    <section aria-labelledby="segments" className={loading ? "stale" : ""}>
      <div className="split-head">
        <h2 id="segments">Where revenue comes from</h2>
        {kinds.length > 0 && <div><label htmlFor="split">Split by</label>
          <select id="split" value={kind} onChange={(e) => setKind(e.target.value)}>
            {kinds.map(([k, title]) => <option key={k} value={k}>{title}</option>)}
          </select></div>}
      </div>
      {basis === "annual" && <p className="note">Shown for fiscal {year}.</p>}
      {!first ? <p className="note">No reliable breakdown for {name}. Either the company did not report one, or it changed its grouping during the year.</p> : <>
        {findings.length > 0 && <Findings items={findings} />}
        <div className="card">
          <header className="card-head"><div>
            <h3>{name[0].toUpperCase() + name.slice(1)} by {kinds.find(([k]) => k === kind)?.[1].toLowerCase()}</h3>
            <p className="note">Growth is against the {basis === "annual" ? "year before" : "same quarter a year earlier"}. “Added to growth” is in percentage points; together the parts explain the company’s growth.</p>
          </div></header>
          <div className="scroll">
            <table className="parts">
              <thead><tr><th>Name</th><th>Share of revenue</th><th className="r">Revenue</th><th className="r">Growth</th><th className="r">Added to growth</th>
                {profit && <><th className="r">{profit === "gross profit" ? "Gross profit" : "Operating income"}</th><th className="r">Margin</th></>}</tr></thead>
              <tbody>
                {parts.map((p) => (
                  <tr key={String(p.segment_id)}>
                    <td>{p.segment_name}</td>
                    <td><span className="share"><i style={{ width: `${Number(p.revenue_share)}%` }} /></span><span className="share-n">{pct(p.revenue_share)}</span></td>
                    <td className="r">{money(p.revenue)}</td>
                    <td className="r">{change(p.revenue_growth, "%")}</td>
                    <td className="r">{change(p.growth_contribution, " pp")}</td>
                    {profit && <><td className="r">{money(p.segment_profit)}</td><td className="r">{pct(p.segment_margin)}</td></>}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {first.comparison === "regrouped" && <p className="note">Growth is n/a because the company has since regrouped these parts, so the year before is not comparable.</p>}
          {first.comparison === "no prior period" && <p className="note">Growth is n/a because no comparable figures for the year before are loaded.</p>}
          {Math.abs(unallocated) >= 1e6 && <p className="note">{money(unallocated)} of revenue is reported outside these parts.</p>}
          {profit && <p className="note">Segment profit is before costs the company does not assign to a segment, so it may not add up to company profit.</p>}
          <p className="note">Source: <a href={String(first.document_url)} target="_blank" rel="noreferrer">{first.form_type} filed {day(first.filed_date)}</a>
            {first.is_derived && <>, minus the first nine months in <a href={String(first.nine_month_document_url)} target="_blank" rel="noreferrer">the third-quarter 10-Q</a>. Companies do not file a separate fourth quarter.</>}</p>
          {run.length === 1 && cut && <p className="note">No chart: the periods next to this one use a different grouping.</p>}
        </div>
        {run.length > 1 && <Chart title="Revenue over time" kind="line" format={money} rows={trend} selected={label({ year, quarter })}
          note={`${parts.length > top.length ? `The ${top.length} largest parts` : "Each part"}, US dollars.${cut ? ` ${label(run[0])} to ${label(run[run.length - 1])} only, because the company grouped these parts differently at other times.` : ""}`}
          series={top.map((p, i) => ({ key: `p${p.segment_id}`, name: String(p.segment_name), color: COLORS[i] }))} />}
      </>}
    </section>
  );
}
