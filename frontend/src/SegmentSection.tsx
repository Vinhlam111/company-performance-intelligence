import { useApi, useUrlState, type Row, type Segments } from "./api";
import { Chart } from "./charts";
import { day, money, pct, signed } from "./format";
import { Findings, Status } from "./ui";

const KINDS: [string, string][] = [["business", "Business segments"], ["product", "Products and services"], ["geographic", "Regions"]];
const COLORS = ["var(--s1)", "var(--s2)", "var(--s3)", "var(--s4)", "var(--s5)"];
const change = (v: unknown, unit: "%" | " pp") => typeof v === "number" ? signed(v, unit) : "n/a";

/** Where revenue comes from: one breakdown for one fiscal year, and its largest parts over time. */
export function SegmentSection({ ticker, year, selectedYear }: { ticker: string; year: number; selectedYear: number }) {
  const { data, error, loading } = useApi<Segments>(`/api/companies/${ticker}/segments`);
  const [wanted, setKind] = useUrlState("split", "business");
  if (error) return <Status error={error} />;
  if (!data) return <Status />;

  const kinds = KINDS.filter(([k]) => data.rows.some((r) => r.segment_type === k));
  if (!kinds.length) return null;
  const kind = kinds.some(([k]) => k === wanted) ? wanted : kinds[0][0];
  const all = data.rows.filter((r) => r.segment_type === kind);
  const parts = all.filter((r) => r.fiscal_year === year);
  const findings = data.insights.filter((i) => i.segment_type === kind && i.fiscal_year === year);
  const first = parts[0];
  const basis = parts.find((p) => p.profit_basis)?.profit_basis;
  const unallocated = Number(first?.unallocated_revenue ?? 0);

  const top = parts.slice(0, COLORS.length);
  const years = [...new Set(all.map((r) => Number(r.fiscal_year)))].sort();
  // Draw only the run of comparable years around the selected one: a line across a regrouping would show a false jump.
  const starts = years.filter((y) => !all.find((r) => r.fiscal_year === y)?.is_comparable);
  const from = Math.max(...starts.filter((y) => y <= year));
  const until = Math.min(...starts.filter((y) => y > year));
  const run = years.filter((y) => y >= from && y < until);
  const trend = run.map((y) => {
    const row: Row = { label: `FY${y}` };
    for (const p of top) row[`p${p.segment_id}`] = all.find((r) => r.fiscal_year === y && r.segment_id === p.segment_id)?.revenue ?? null;
    return row;
  });

  return (
    <section aria-labelledby="segments" className={loading ? "stale" : ""}>
      <div className="split-head">
        <h2 id="segments">Where revenue comes from</h2>
        <div><label htmlFor="split">Split by</label>
          <select id="split" value={kind} onChange={(e) => setKind(e.target.value)}>
            {kinds.map(([k, name]) => <option key={k} value={k}>{name}</option>)}
          </select></div>
      </div>
      {year !== selectedYear && <p className="note">Shown for fiscal {year}, the last full year.</p>}
      {!first ? <p className="note">No breakdown for fiscal {year}.</p> : <>
        {findings.length > 0 && <Findings items={findings} />}
        <div className="card">
          <header className="card-head"><div>
            <h3>Fiscal {year} by {kinds.find(([k]) => k === kind)?.[1].toLowerCase()}</h3>
            <p className="note">“Added to growth” is in percentage points. Together the parts explain the company’s growth.</p>
          </div></header>
          <div className="scroll">
            <table className="parts">
              <thead><tr><th>Name</th><th>Share of revenue</th><th className="r">Revenue</th><th className="r">Growth</th><th className="r">Added to growth</th>
                {basis && <><th className="r">{basis === "gross profit" ? "Gross profit" : "Operating income"}</th><th className="r">Margin</th></>}</tr></thead>
              <tbody>
                {parts.map((p) => (
                  <tr key={String(p.segment_id)}>
                    <td>{p.segment_name}</td>
                    <td><span className="share"><i style={{ width: `${Number(p.revenue_share)}%` }} /></span><span className="share-n">{pct(p.revenue_share)}</span></td>
                    <td className="r">{money(p.revenue)}</td>
                    <td className="r">{change(p.revenue_growth, "%")}</td>
                    <td className="r">{change(p.growth_contribution, " pp")}</td>
                    {basis && <><td className="r">{money(p.segment_profit)}</td><td className="r">{pct(p.segment_margin)}</td></>}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {!first.is_comparable && <p className="note">Growth is n/a because {years[0] === year ? "this is the first year loaded" : "the company regrouped these parts, so the year before is not comparable"}.</p>}
          {Math.abs(unallocated) >= 1e6 && <p className="note">{money(unallocated)} of revenue is reported outside these parts.</p>}
          {basis && <p className="note">Segment profit is before costs the company does not assign to a segment, so it may not add up to company profit.</p>}
          <p className="note">Source: <a href={String(first.document_url)} target="_blank" rel="noreferrer">10-K filed {day(first.filed_date)}</a></p>
        </div>
        {run.length > 1 && <Chart title="Revenue over time" kind="line" format={money} rows={trend} selected={`FY${year}`}
          note={`${parts.length > top.length ? `The ${top.length} largest parts` : "Each part"}, US dollars.${run.length < years.length ? ` Covers FY${run[0]} to FY${run.at(-1)} because the company grouped these parts differently in other years.` : ""}`}
          series={top.map((p, i) => ({ key: `p${p.segment_id}`, name: String(p.segment_name), color: COLORS[i] }))} />}
      </>}
    </section>
  );
}
